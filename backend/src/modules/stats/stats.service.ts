/**
 * Statistics Service — aggregate analytics queries.
 *
 * Returns summary statistics about the cached result database.
 * Designed to be the data source for a future admin dashboard.
 */

import prisma from '../../config/database';
import { StatisticsResponse } from '../results/result.types';
import { logger } from '../../utils/logger';

export const statsService = {
  /**
   * Returns aggregate statistics about the cached results database.
   *
   * Runs several efficient GROUP BY queries in parallel. No window
   * functions are needed here — these are simple aggregates.
   */
  async getStatistics(): Promise<StatisticsResponse> {
    logger.debug('Fetching statistics');

    const [
      totalStudents,
      totalSemesterResults,
      branchStats,
      batchStats,
      cgpaAgg,
      lastUpdatedRow,
    ] = await Promise.all([
      // Total cached students
      prisma.student.count(),

      // Total semester results (all semesters across all students)
      prisma.semesterResult.count(),

      // Per-branch count and average CGPA
      prisma.student.groupBy({
        by: ['branch'],
        _count: { rollNo: true },
        _avg:   { cgpa: true },
        orderBy: { _count: { rollNo: 'desc' } },
      }),

      // Per-batch count and average CGPA
      prisma.student.groupBy({
        by: ['batch'],
        _count: { rollNo: true },
        _avg:   { cgpa: true },
        orderBy: { batch: 'asc' },
      }),

      // Highest and average CGPA across all students
      prisma.student.aggregate({
        _max: { cgpa: true },
        _avg: { cgpa: true },
      }),

      // Most recently updated record
      prisma.student.findFirst({
        select: { updatedAt: true },
        orderBy: { updatedAt: 'desc' },
      }),
    ]);

    return {
      totalStudents,
      totalSemesterResults,
      byBranch: branchStats.map((r) => ({
        branch:  r.branch,
        count:   r._count.rollNo,
        avgCgpa: Math.round((r._avg.cgpa ?? 0) * 100) / 100,
      })),
      byBatch: batchStats.map((r) => ({
        batch:   r.batch,
        count:   r._count.rollNo,
        avgCgpa: Math.round((r._avg.cgpa ?? 0) * 100) / 100,
      })),
      highestCgpa: cgpaAgg._max.cgpa,
      averageCgpa:
        cgpaAgg._avg.cgpa !== null
          ? Math.round(cgpaAgg._avg.cgpa * 100) / 100
          : null,
      lastUpdated: lastUpdatedRow?.updatedAt ?? null,
    };
  },
};
