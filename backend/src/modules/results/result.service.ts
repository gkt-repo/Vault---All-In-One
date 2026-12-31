/**
 * Result Service — business logic for the results module.
 *
 * Two responsibilities:
 *   1. checkCache(rollNo)   → returns cached result or signals a cache miss.
 *   2. storeResult(dto)     → validates and persists a Flutter-submitted result.
 *   3. clearCache(rollNo)   → clears a stale record (force-refresh flow).
 *
 * The service does NOT contact the NITH server. That responsibility belongs
 * entirely to the Flutter WebView (which is already doing it for the user).
 */

import { resultRepository } from './result.repository';
import { CacheResultDto, RankingsQuery } from './result.dto';
import {
  CacheCheckResponse,
  CachedRollsResponse,
  CacheWriteResponse,
  RankingsListResponse,
  RefreshResponse,
} from './result.types';
import {
  isValidNithRollNumber,
  resolveYearRankCohortLabel,
} from '../../utils/rollNumber';
import { logger } from '../../utils/logger';

export const resultService = {
  /**
   * Checks whether a student's result is in the cache.
   *
   * Returns:
   *   { cached: true,  source: 'CACHE', data: StudentWithDetails }
   *     → Flutter should show the native result screen.
   *
   *   { cached: false, source: 'NITH' }
   *     → Flutter should open the WebView (existing flow).
   */
  async checkCache(rawRollNo: string): Promise<CacheCheckResponse> {
    const rollNo = rawRollNo.toUpperCase().trim();

    if (!isValidNithRollNumber(rollNo)) {
      // Return a cache miss instead of throwing; Flutter will let the
      // existing WebView handle invalid numbers with its own error UX.
      logger.debug('Roll number has invalid NITH prefix', { rollNo });
      return { cached: false, source: 'NITH' };
    }

    logger.debug('Checking cache', { rollNo });
    const student = await resultRepository.findByRollNo(rollNo);

    if (student) {
      logger.info('Cache hit', { rollNo, cgpa: student.cgpa });
      return { cached: true, source: 'CACHE', data: student };
    }

    logger.info('Cache miss', { rollNo });
    return { cached: false, source: 'NITH' };
  },

  /**
   * Returns cached roll numbers matching [rawPrefix] with numeric serial > [after]
   * so clients can skip already-cached rolls in a single request.
   */
  async getCachedRolls(
    rawPrefix: string,
    after: number,
    freshDays?: number,
  ): Promise<CachedRollsResponse> {
    const prefix = rawPrefix.toUpperCase().trim();
    if (!isValidNithRollNumber(`${prefix}001`)) {
      return { prefix, after, cachedRolls: [] };
    }
    const cachedRolls = await resultRepository.findCachedRollsByPrefix(
      prefix,
      after,
      freshDays,
    );
    return { prefix, after, cachedRolls };
  },

  /**
   * Returns ranked students for either a branch cohort (batch + branch +
   * programme) or a batch year (optionally filtered to a year-rank cohort,
   * where B.Tech, Dual Degree, and B.Arch share one list and M.Tech is separate).
   */
  async getRankings(query: RankingsQuery): Promise<RankingsListResponse> {
    const yearCohortLabel =
      query.scope === 'year' && query.programme
        ? resolveYearRankCohortLabel(query.programme)
        : undefined;

    if (!isValidNithRollNumber(`${query.batch}XX`)) {
      return query.scope === 'branch'
        ? {
            scope: 'branch',
            batch: query.batch,
            branch: query.branch,
            programme: query.programme,
            total: 0,
            entries: [],
          }
        : {
            scope: 'year',
            batch: query.batch,
            ...(yearCohortLabel ? { programme: yearCohortLabel } : {}),
            total: 0,
            entries: [],
          };
    }

    if (query.scope === 'branch') {
      const branch = query.branch ?? '';
      const programme = query.programme ?? '';
      const { total, entries } = await resultRepository.findRankings({
        scope: 'branch',
        batch: query.batch,
        branch,
        programme,
      });
      return {
        scope: 'branch',
        batch: query.batch,
        branch,
        programme,
        total,
        entries,
      };
    }

    const { total, entries } = await resultRepository.findRankings({
      scope: 'year',
      batch: query.batch,
      programme: query.programme,
    });
    return {
      scope: 'year',
      batch: query.batch,
      ...(yearCohortLabel ? { programme: yearCohortLabel } : {}),
      total,
      entries,
    };
  },

  /**
   * Stores a result submitted by the Flutter app after the WebView parsed it.
   *
   * The DTO is already validated by the Zod middleware before reaching here.
   * This method simply delegates to the repository and handles logging.
   */
  async storeResult(dto: CacheResultDto): Promise<CacheWriteResponse> {
    logger.info('Storing result from Flutter WebView', {
      rollNo: dto.rollNo,
      semester: dto.semester,
      cgpa: dto.cgpa,
    });

    await resultRepository.upsertStudent(dto);

    logger.info('Result cached successfully', { rollNo: dto.rollNo });
    return {
      success: true,
      message: 'Result cached successfully.',
      rollNo: dto.rollNo,
    };
  },

  /**
   * Clears the cached record for a roll number so the next search
   * fetches a fresh result via the WebView.
   *
   * Used by the force-refresh endpoint. The actual re-fetch happens
   * on the Flutter side (the client reopens the WebView).
   */
  async clearCache(rollNo: string): Promise<RefreshResponse> {
    const deleted = await resultRepository.deleteByRollNo(rollNo);

    if (deleted) {
      logger.info('Cache cleared for force-refresh', { rollNo });
      return {
        success: true,
        message: `Cache cleared for ${rollNo}. The app will re-fetch from NITH on the next search.`,
      };
    }

    logger.debug('Force-refresh requested but record was not cached', { rollNo });
    return {
      success: true,
      message: `No cached record found for ${rollNo}.`,
    };
  },
};
