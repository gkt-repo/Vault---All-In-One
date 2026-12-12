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
import { StudentWithDetails } from './result.types';
import { parseRollNumber } from '../../utils/rollNumber';

// ─── Raw SQL result row shape ─────────────────────────────────────────────────

interface RankingRow {
  roll_no: string;
  branch_rank: bigint;
  year_rank: bigint;
}

// ─────────────────────────────────────────────────────────────────────────────

function getBranchRankThreshold(branch: string): number {
  if (branch.includes('Mathematics')) return 45;
  if (branch.includes('Material Science')) return 30;
  return 100;
}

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

    const threshold = getBranchRankThreshold(student.branch);

    // Count only students in the same batch AND branch (e.g., only 24BMA...)
    const branchBatchCount = await prisma.student.count({
      where: { branch: student.branch, batch: student.batch },
    });

    if (branchBatchCount < threshold) {
      return {
        ...student,
        rankings: { branchRank: 0, yearRank: 0 },
        semesterResults: student.semesterResults.map((sr) => ({
          ...sr,
          subjects: sr.subjects,
        })),
      };
    }

    // Two rankings only:
    //   branch_rank → within the same batch + branch (e.g. only 24BMA students)
    //   year_rank   → within the same batch year across all branches (e.g. all 24XXX students)
    //
    // IMPORTANT: Window functions are evaluated AFTER the WHERE clause in PostgreSQL.
    // Wrapping in a subquery ensures RANK() runs over ALL students first, then
    // the outer WHERE picks out only the target student's row.
    const rankingRows = await prisma.$queryRaw<RankingRow[]>`
      SELECT branch_rank, year_rank
      FROM (
        SELECT
          roll_no,
          RANK() OVER(PARTITION BY branch, batch ORDER BY cgpa DESC) AS branch_rank,
          RANK() OVER(PARTITION BY batch         ORDER BY cgpa DESC) AS year_rank
        FROM students
      ) AS ranked
      WHERE roll_no = ${rollNo}
    `;

    // Year rank is only revealed when ALL branches in this batch year have
    // individually met their thresholds (same rules: 45 for Maths, 30 for
    // Material Science, 100 for everything else).
    const batchBranchCounts = await prisma.$queryRaw<{ branch: string; count: number }[]>`
      SELECT branch, COUNT(*)::int AS count
      FROM students
      WHERE batch = ${student.batch}
      GROUP BY branch
    `;

    const allBranchesUnlocked = batchBranchCounts.every(
      ({ branch, count }) => count >= getBranchRankThreshold(branch),
    );

    // Note: PostgreSQL RANK() returns bigint; convert to number for the API.
    const r = rankingRows[0];
    const rankings = {
      branchRank: Number(r?.branch_rank ?? 1),
      yearRank:   allBranchesUnlocked ? Number(r?.year_rank ?? 1) : 0,
    };

    return {
      ...student,
      rankings,
      semesterResults: student.semesterResults.map((sr) => ({
        ...sr,
        subjects: sr.subjects,
      })),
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
    // Infer branch/programme from roll number if not supplied by Flutter
    const parsed = parseRollNumber(dto.rollNo);
    const branch =
      dto.branch && dto.branch.trim().length > 0 ? dto.branch.trim() : parsed.branch;
    const programme =
      dto.programme && dto.programme.trim().length > 0
        ? dto.programme.trim()
        : parsed.programme;
    const batch = parsed.batch;

    await prisma.$transaction(async (tx) => {
      const existing = await tx.student.findUnique({
        where: { rollNo: dto.rollNo },
        select: { latestSemester: true },
      });
      const shouldPromoteLatest =
        !existing || dto.semester === 0 || dto.semester >= existing.latestSemester;

      // 1. Upsert the student row without regressing latest semester summary
      await tx.student.upsert({
        where: { rollNo: dto.rollNo },
        create: {
          rollNo:         dto.rollNo,
          name:           dto.name,
          branch,
          programme,
          batch,
          latestSemester: dto.semester,
          cgpa:           dto.cgpa,
          sgpa:           dto.sgpa,
        },
        update: {
          name:           dto.name,
          branch,
          programme,
          batch,
          ...(shouldPromoteLatest
            ? {
                latestSemester: dto.semester,
                cgpa:           dto.cgpa,
                sgpa:           dto.sgpa,
              }
            : {}),
        },
      });

      // 2. Upsert the semester_result row (current semester)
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

      // 3. Upsert past semesters if provided
      if (dto.pastSemesters && dto.pastSemesters.length > 0) {
        for (const ps of dto.pastSemesters) {
          if (ps.semester === dto.semester) continue; // Already upserted above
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
