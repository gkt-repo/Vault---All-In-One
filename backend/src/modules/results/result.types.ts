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
  /** Rank within the same batch + branch (e.g. only 24BMA students), ordered by CGPA descending. */
  branchRank: number;
  /** Rank within the same batch year across ALL branches (e.g. all 24XXX students), ordered by CGPA descending. */
  yearRank: number;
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

/** Returned by GET /api/results/cached-rolls?prefix=...&after=... */
export interface CachedRollsResponse {
  prefix: string;
  after: number;
  cachedRolls: string[];
}

export type RankingScope = 'branch' | 'year';

export interface RankingEntry {
  rank: number;
  rollNo: string;
  name: string;
  branch: string;
  programme: string;
  latestSemester: number;
  cgpa: number;
  sgpa: number;
}

/** Returned by GET /api/results/rankings?scope=...&batch=... */
export interface RankingsListResponse {
  scope: RankingScope;
  batch: string;
  branch?: string;
  programme?: string;
  total: number;
  entries: RankingEntry[];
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
