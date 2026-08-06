/**
 * TypeScript interfaces for the NITH result domain.
 *
 * These mirror the Prisma model shapes but with camelCase field names
 * and some additional computed fields (rankings).
 */

// ─── Database entity shapes ───────────────────────────────────────────────────

export interface Student {
  rollNo: string;
  name: string;
  branch: string;
  programme: string;
  batch: string;
  latestSemester: number;
  cgpa: number;
  sgpa: number;
  createdAt: Date;
  updatedAt: Date;
}

export interface SemesterResult {
  id: number;
  rollNo: string;
  semester: number;
  sgpa: number;
  cgpa: number;
  createdAt: Date;
  updatedAt: Date;
  subjects: Subject[];
}

export interface Subject {
  id: number;
  semesterResultId: number;
  subjectCode: string;
  subjectName: string;
  credits: number;
  grade: string;
  gradePoints: number;
}

// ─── Computed rankings ────────────────────────────────────────────────────────

export interface Rankings {
  /** Rank within the same branch, ordered by CGPA descending. */
  branchRank: number;
  /** Rank within the same batch (admission year), ordered by CGPA descending. */
  batchRank: number;
  /** Rank across ALL cached students, ordered by CGPA descending. */
  overallRank: number;
  /**
   * Percentage of cached students this student scored BETTER than.
   * Value is 0–100. 0 = bottom of the class, 100 = absolute topper.
   * Formula: PERCENT_RANK() OVER(ORDER BY cgpa) * 100
   */
  percentile: number;
}

// ─── Rich student record (with nested semester data and rankings) ──────────────

export interface StudentWithDetails extends Student {
  rankings: Rankings;
  semesterResults: SemesterResult[];
}

// ─── API response shapes ──────────────────────────────────────────────────────

/** Returned by GET /api/results/:rollNo */
export interface CacheCheckResponse {
  cached: boolean;
  source: 'CACHE' | 'NITH';
  data?: StudentWithDetails;
}

/** Returned by POST /api/results/cache */
export interface CacheWriteResponse {
  success: boolean;
  message: string;
  rollNo: string;
}

/** Returned by POST /api/results/:rollNo/refresh */
export interface RefreshResponse {
  success: boolean;
  message: string;
}

/** Returned by POST /api/admin/recompute-ranks */
export interface RecomputeResponse {
  success: boolean;
  studentsProcessed: number;
}

/** Returned by GET /api/statistics */
export interface StatisticsResponse {
  totalStudents: number;
  totalSemesterResults: number;
  byBranch: Array<{ branch: string; count: number; avgCgpa: number }>;
  byBatch: Array<{ batch: string; count: number; avgCgpa: number }>;
  highestCgpa: number | null;
  averageCgpa: number | null;
  lastUpdated: Date | null;
}
