/**
 * Admin Service — privileged operations.
 *
 * recomputeRanks:
 *   Rankings are always computed on-the-fly via window functions when a
 *   student is looked up. This endpoint exists as a no-op placeholder for
 *   future admin use (e.g. triggering a batch analytics refresh, clearing
 *   all caches, or running data quality checks).
 *
 *   If you add a materialised-view or a computed rankings table in the future,
 *   populate the refresh logic here.
 */

import prisma from '../../config/database';
import { RecomputeResponse } from '../results/result.types';
import { logger } from '../../utils/logger';

export const adminService = {
  /**
   * Triggers a re-validation / refresh of aggregate data.
   *
   * Currently: counts the total number of students and logs it.
   * Rankings are computed lazily via SQL window functions, so there is no
   * pre-computation step required.
   *
   * Extend this method when materialised views or denormalised ranking
   * tables are introduced in a future phase.
   */
  async recomputeRanks(): Promise<RecomputeResponse> {
    const studentsProcessed = await prisma.student.count();
    logger.info('Admin recompute-ranks called', { studentsProcessed });

    // Future: if rankings are materialised, refresh the view here.
    // await prisma.$executeRaw`REFRESH MATERIALIZED VIEW branch_leaderboard`;

    return {
      success: true,
      studentsProcessed,
    };
  },
};
