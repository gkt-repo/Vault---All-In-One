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
import { CacheResultDto } from './result.dto';
import {
  CacheCheckResponse,
  CacheWriteResponse,
  RefreshResponse,
} from './result.types';
import { isValidNithRollNumber } from '../../utils/rollNumber';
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
