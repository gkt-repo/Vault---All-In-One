/**
 * Result Repository — all database operations for the results module.
 *
 * Responsibilities:
 *   • findByRollNo  — cache lookup + rankings (window functions)
 *   • upsertStudent — store/update a parsed result from Flutter
 *   • deleteByRollNo — used by the force-refresh endpoint
 *
 * Rankings are computed using PostgreSQL window functions in a single
 * raw SQL query. No ranking arithmetic is done in JavaScript.
 */

import prisma from '../../config/database';
import { CacheResultDto } from './result.dto';
import { RankingEntry, StudentWithDetails } from './result.types';
import {
  isUgYearRankProgramme,
  normalizeBranchName,
  parseRollNumber,
} from '../../utils/rollNumber';

// ─── Raw SQL result row shape ─────────────────────────────────────────────────

interface RankingRow {
  roll_no: string;
  branch_rank: bigint;
  year_rank: bigint;
}

interface RankingListRow {
  rank: bigint;
  total_count: bigint;
  roll_no: string;
  name: string;
  branch: string;
  programme: string;
  latest_semester: number;
  cgpa: number;
  sgpa: number;
}

export type FindRankingsParams =
  | { scope: 'branch'; batch: string; branch: string; programme: string }
  | { scope: 'year'; batch: string; programme?: string };

const MAX_RANKINGS_ROWS = 5000;

// ─────────────────────────────────────────────────────────────────────────────

export const resultRepository = {
  /**
   * Looks up a student by roll number and computes their rankings.
   *
   * Rankings are computed across ALL students currently in the database
   * using PostgreSQL window functions — not in JavaScript.
   *
   * Returns null if the roll number is not in the cache.
   */
  async findByRollNo(rollNo: string): Promise<StudentWithDetails | null> {
    // First, check if the student exists and fetch full nested data
    const student = await prisma.student.findUnique({
      where: { rollNo },
      include: {
        semesterResults: {
          orderBy: { semester: 'asc' },
          include: {
            subjects: { orderBy: { subjectCode: 'asc' } },
          },
        },
      },
    });

    if (!student) return null;

    // Two rankings only:
    //   branch_rank → within the same batch + branch + programme (keeps B.Tech, M.Tech & Dual Degree separate)
    //   year_rank   → within the same batch + year-rank cohort across all branches
    //                 (B.Tech, Dual Degree & B.Arch share the UG cohort; M.Tech and other
    //                 programmes stay separate)
    //
    // IMPORTANT: Window functions are evaluated AFTER the WHERE clause in PostgreSQL.
    // Wrapping in a subquery ensures RANK() runs over ALL students first, then
    // the outer WHERE picks out only the target student's row.
    const rankingRows = await prisma.$queryRaw<RankingRow[]>`
      SELECT branch_rank, year_rank
      FROM (
        SELECT
          roll_no,
          RANK() OVER(PARTITION BY branch, batch, programme ORDER BY cgpa DESC) AS branch_rank,
          RANK() OVER(
            PARTITION BY
              batch,
              CASE
                WHEN programme IN ('B.Tech', 'Dual Degree', 'B.Arch') THEN 'UG'
                ELSE programme
              END
            ORDER BY cgpa DESC
          ) AS year_rank
        FROM students
      ) AS ranked
      WHERE roll_no = ${rollNo}
    `;

    // Note: PostgreSQL RANK() returns bigint; convert to number for the API.
    // If the student was deleted between findUnique and the ranking query,
    // treat it as a cache miss instead of fabricating rank #1.
    const r = rankingRows[0];
    if (!r) return null;
    const rankings = {
      branchRank: Number(r.branch_rank),
      yearRank:   Number(r.year_rank),
    };

    return {
      ...student,
      rankings,
      semesterResults: student.semesterResults,
    };
  },

  /**
   * Inserts or updates a student record from a Flutter-submitted result.
   *
   * Strategy:
   *   1. Upsert the student row (roll_no is the unique key).
   *   2. Upsert the semester_result row (roll_no + semester is unique).
   *   3. Delete existing subjects for that semester and re-insert them.
   *      (Subjects have no natural key, so delete-and-recreate is safest.)
   *
   * This is intentionally done in a transaction so that a partial failure
   * does not leave the database in an inconsistent state.
   */
  async upsertStudent(dto: CacheResultDto): Promise<void> {
    // Infer branch/programme from roll number when missing or "Unknown",
    // and canonicalize known branch name aliases so rankings never split.
    const parsed = parseRollNumber(dto.rollNo);
    const rawBranch = dto.branch?.trim();
    const rawProgramme = dto.programme?.trim();
    const branch =
      rawBranch && rawBranch.toLowerCase() !== 'unknown'
        ? normalizeBranchName(rawBranch)
        : parsed.branch;
    const programme =
      rawProgramme && rawProgramme.toLowerCase() !== 'unknown'
        ? rawProgramme
        : parsed.programme;
    const batch = parsed.batch;

    // Determine the highest semester present across top-level DTO and pastSemesters
    // so a defaulted semester=0 never downgrades an existing student snapshot.
    const latestPast = dto.pastSemesters?.reduce<
      NonNullable<CacheResultDto['pastSemesters']>[number] | undefined
    >(
      (best, cur) => (!best || cur.semester > best.semester ? cur : best),
      undefined,
    );
    const useLatestPast =
      latestPast !== undefined &&
      (dto.semester === 0 || latestPast.semester > dto.semester);
    const topSemester = useLatestPast ? latestPast.semester : dto.semester;
    const topCgpa = useLatestPast ? latestPast.cgpa : dto.cgpa;
    const topSgpa = useLatestPast ? latestPast.sgpa : dto.sgpa;

    await prisma.$transaction(async (tx) => {
      const existing = await tx.student.findUnique({
        where: { rollNo: dto.rollNo },
        select: { latestSemester: true },
      });
      const shouldPromoteLatest =
        !existing ||
        (topSemester > 0 && topSemester >= existing.latestSemester) ||
        (topSemester === 0 && existing.latestSemester === 0);

      // 1. Upsert the student row without regressing latest semester summary
      await tx.student.upsert({
        where: { rollNo: dto.rollNo },
        create: {
          rollNo:         dto.rollNo,
          name:           dto.name,
          branch,
          programme,
          batch,
          latestSemester: topSemester,
          cgpa:           topCgpa,
          sgpa:           topSgpa,
        },
        update: {
          name:           dto.name,
          branch,
          programme,
          batch,
          ...(shouldPromoteLatest
            ? {
                latestSemester: topSemester,
                cgpa:           topCgpa,
                sgpa:           topSgpa,
              }
            : {}),
        },
      });

      // 2. Upsert the semester_result row for dto.semester unless it's a defaulted
      //    semester=0 and real pastSemesters were supplied.
      const shouldStoreTopRow =
        dto.semester > 0 || !dto.pastSemesters || dto.pastSemesters.length === 0;
      if (shouldStoreTopRow) {
        const semesterResult = await tx.semesterResult.upsert({
          where: {
            rollNo_semester: { rollNo: dto.rollNo, semester: dto.semester },
          },
          create: {
            rollNo:   dto.rollNo,
            semester: dto.semester,
            sgpa:     dto.sgpa,
            cgpa:     dto.cgpa,
          },
          update: {
            sgpa: dto.sgpa,
            cgpa: dto.cgpa,
          },
        });

        // Clear old subjects for THIS specific semester and insert the fresh ones
        await tx.subject.deleteMany({
          where: { semesterResultId: semesterResult.id },
        });

        if (dto.subjects && dto.subjects.length > 0) {
          await tx.subject.createMany({
            data: dto.subjects.map((sub) => ({
              semesterResultId: semesterResult.id,
              subjectCode:      sub.subjectCode,
              subjectName:      sub.subjectName,
              credits:          sub.credits,
              grade:            sub.grade,
              gradePoints:      sub.gradePoints,
            })),
          });
        }
      }

      // 3. Upsert past semesters if provided
      if (dto.pastSemesters && dto.pastSemesters.length > 0) {
        for (const ps of dto.pastSemesters) {
          if (shouldStoreTopRow && ps.semester === dto.semester) continue; // Already upserted above
          const psResult = await tx.semesterResult.upsert({
            where: {
              rollNo_semester: { rollNo: dto.rollNo, semester: ps.semester },
            },
            create: {
              rollNo:   dto.rollNo,
              semester: ps.semester,
              sgpa:     ps.sgpa,
              cgpa:     ps.cgpa,
            },
            update: {
              sgpa: ps.sgpa,
              cgpa: ps.cgpa,
            },
          });

          // Clear old subjects and insert new ones for this past semester
          await tx.subject.deleteMany({
            where: { semesterResultId: psResult.id },
          });

          if (ps.subjects && ps.subjects.length > 0) {
            await tx.subject.createMany({
              data: ps.subjects.map((sub) => ({
                semesterResultId: psResult.id,
                subjectCode:      sub.subjectCode,
                subjectName:      sub.subjectName,
                credits:          sub.credits,
                grade:            sub.grade,
                gradePoints:      sub.gradePoints,
              })),
            });
          }
        }
      }
    });
  },

  /**
   * Returns cached roll numbers matching [prefix] whose trailing numeric
   * serial is strictly greater than [after], sorted in ascending serial order.
   * When [freshDays] is provided, only students updated within the last
   * [freshDays] days are returned so older cached rows can be refreshed.
   */
  async findCachedRollsByPrefix(
    prefix: string,
    after: number,
    freshDays?: number,
  ): Promise<string[]> {
    const minUpdatedAt = freshDays
      ? new Date(Date.now() - freshDays * 24 * 60 * 60 * 1000)
      : undefined;
    const rows = await prisma.student.findMany({
      where: {
        rollNo: { startsWith: prefix },
        ...(minUpdatedAt ? { updatedAt: { gte: minUpdatedAt } } : {}),
      },
      select: { rollNo: true },
      orderBy: { rollNo: 'asc' },
    });

    const pattern = new RegExp(`^${prefix}(\\d+)$`);
    const matched: Array<{ num: number; rollNo: string }> = [];
    for (const row of rows) {
      const m = pattern.exec(row.rollNo);
      if (!m) continue;
      const num = Number.parseInt(m[1], 10);
      if (Number.isInteger(num) && num > after) {
        matched.push({ num, rollNo: row.rollNo });
      }
    }
    matched.sort((a, b) => a.num - b.num);
    return matched.slice(0, 500).map((item) => item.rollNo);
  },

  /**
   * Returns all students in a branch cohort or batch year ordered by rank.
   *
   * Matches the exact partition definitions used in findByRollNo:
   *   • branch → batch + branch + programme
   *   • year   → batch + year-rank cohort (B.Tech, Dual Degree & B.Arch share
   *              the UG cohort; M.Tech and other programmes stay separate;
   *              omitting programme returns the full batch for older app builds)
   */
  async findRankings(
    params: FindRankingsParams,
  ): Promise<{ total: number; entries: RankingEntry[] }> {
    const rows =
      params.scope === 'branch'
        ? await prisma.$queryRaw<RankingListRow[]>`
            SELECT
              RANK() OVER (ORDER BY cgpa DESC) AS rank,
              COUNT(*) OVER () AS total_count,
              roll_no,
              name,
              branch,
              programme,
              latest_semester,
              cgpa,
              sgpa
            FROM students
            WHERE batch = ${params.batch}
              AND branch = ${params.branch}
              AND programme = ${params.programme}
            ORDER BY cgpa DESC, roll_no ASC
            LIMIT ${MAX_RANKINGS_ROWS}
          `
        : params.programme
          ? isUgYearRankProgramme(params.programme)
            ? await prisma.$queryRaw<RankingListRow[]>`
                SELECT
                  RANK() OVER (ORDER BY cgpa DESC) AS rank,
                  COUNT(*) OVER () AS total_count,
                  roll_no,
                  name,
                  branch,
                  programme,
                  latest_semester,
                  cgpa,
                  sgpa
                FROM students
                WHERE batch = ${params.batch}
                  AND programme IN ('B.Tech', 'Dual Degree', 'B.Arch')
                ORDER BY cgpa DESC, roll_no ASC
                LIMIT ${MAX_RANKINGS_ROWS}
              `
            : await prisma.$queryRaw<RankingListRow[]>`
                SELECT
                  RANK() OVER (ORDER BY cgpa DESC) AS rank,
                  COUNT(*) OVER () AS total_count,
                  roll_no,
                  name,
                  branch,
                  programme,
                  latest_semester,
                  cgpa,
                  sgpa
                FROM students
                WHERE batch = ${params.batch}
                  AND programme = ${params.programme}
                ORDER BY cgpa DESC, roll_no ASC
                LIMIT ${MAX_RANKINGS_ROWS}
              `
          : await prisma.$queryRaw<RankingListRow[]>`
              SELECT
                RANK() OVER (ORDER BY cgpa DESC) AS rank,
                COUNT(*) OVER () AS total_count,
                roll_no,
                name,
                branch,
                programme,
                latest_semester,
                cgpa,
                sgpa
              FROM students
              WHERE batch = ${params.batch}
              ORDER BY cgpa DESC, roll_no ASC
              LIMIT ${MAX_RANKINGS_ROWS}
            `;

    const total = rows.length > 0 ? Number(rows[0].total_count) : 0;
    const entries: RankingEntry[] = rows.map((row) => ({
      rank: Number(row.rank),
      rollNo: row.roll_no,
      name: row.name,
      branch: row.branch,
      programme: row.programme,
      latestSemester: Number(row.latest_semester),
      cgpa: Number(row.cgpa),
      sgpa: Number(row.sgpa),
    }));
    return { total, entries };
  },

  /**
   * Deletes a student record entirely (used by force-refresh to clear stale cache).
   * Returns true if a record was deleted, false if it didn't exist.
   */
  async deleteByRollNo(rollNo: string): Promise<boolean> {
    try {
      await prisma.student.delete({ where: { rollNo } });
      return true;
    } catch {
      // Prisma throws P2025 if the record is not found
      return false;
    }
  },
};
