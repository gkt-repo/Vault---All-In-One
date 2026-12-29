/**
 * Zod validation schemas (DTOs) for incoming API request bodies.
 *
 * These are the only entry points for external data — all inputs are
 * validated and sanitized before reaching the service or repository.
 */

import { z } from 'zod';
import { isValidNithRollNumber } from '../../utils/rollNumber';

// ─── POST /api/results/cache ──────────────────────────────────────────────────

const subjectSchema = z.object({
  subjectCode: z
    .string()
    .min(1, 'Subject code is required')
    .max(20, 'Subject code too long')
    .trim(),

  subjectName: z
    .string()
    .min(1, 'Subject name is required')
    .max(300, 'Subject name too long')
    .trim(),

  credits: z
    .number({ invalid_type_error: 'Credits must be a number' })
    .finite()
    .min(0)
    .max(20),

  grade: z
    .string()
    .min(1, 'Grade is required')
    .max(5, 'Grade value too long')
    .trim(),

  gradePoints: z
    .number({ invalid_type_error: 'Grade points must be a number' })
    .finite()
    .min(0)
    .max(200), // NITH Sub GP = credits × grade points
});

const optionalCleanLabel = z
  .string()
  .max(100)
  .trim()
  .optional()
  .transform((v) => (v && v.length > 0 ? v : undefined));

export const cacheResultSchema = z.object({
  rollNo: z
    .string()
    .min(4, 'Roll number too short')
    .max(20, 'Roll number too long')
    .trim()
    .toUpperCase()
    .regex(/^[A-Z0-9-]+$/, 'Invalid roll number characters')
    .refine(isValidNithRollNumber, 'Unsupported NITH roll number prefix'),

  name: z
    .string()
    .min(1, 'Name is required')
    .max(200, 'Name too long')
    .trim(),

  /**
   * Branch as extracted from the result page. If absent, the server
   * will infer it from the roll number using the branch map.
   */
  branch: optionalCleanLabel,

  /**
   * Programme as extracted from the result page. If absent, the server
   * will infer it from the roll number.
   */
  programme: optionalCleanLabel,

  cgpa: z
    .number({ invalid_type_error: 'CGPA must be a number' })
    .finite()
    .min(0, 'CGPA cannot be negative')
    .max(10, 'CGPA cannot exceed 10'),

  sgpa: z
    .number({ invalid_type_error: 'SGPA must be a number' })
    .finite()
    .min(0, 'SGPA cannot be negative')
    .max(10, 'SGPA cannot exceed 10'),

  /**
   * Semester number. Optional — will be set to 0 if the page does not
   * expose it explicitly. Rankings are computed per-semester so a missing
   * value is acceptable for now.
   */
  semester: z
    .number({ invalid_type_error: 'Semester must be a number' })
    .int('Semester must be an integer')
    .min(0, 'Semester cannot be negative')
    .max(12, 'Semester cannot exceed 12')
    .optional()
    .default(0),

  subjects: z
    .array(subjectSchema)
    .min(1, 'At least one subject is required')
    .max(30, 'Too many subjects (max 30)'),

  pastSemesters: z
    .array(
      z.object({
        semester: z.number().int().min(1).max(12),
        sgpa: z.number().finite().min(0).max(10),
        cgpa: z.number().finite().min(0).max(10),
        subjects: z.array(subjectSchema).optional().default([]),
      })
    )
    .optional(),
});

export type CacheResultDto = z.infer<typeof cacheResultSchema>;

// ─── GET /api/results/:rollNo — params ────────────────────────────────────────

export const rollNoParamSchema = z.object({
  rollNo: z
    .string()
    .min(4, 'Roll number too short')
    .max(20, 'Roll number too long')
    .trim()
    .toUpperCase()
    .regex(/^[A-Z0-9-]+$/, 'Invalid roll number characters'),
});

export type RollNoParam = z.infer<typeof rollNoParamSchema>;

// ─── GET /api/results/cached-rolls — query ────────────────────────────────────

export const cachedRollsQuerySchema = z.object({
  prefix: z
    .string()
    .min(3, 'Prefix too short')
    .max(12, 'Prefix too long')
    .trim()
    .toUpperCase()
    .regex(/^\d{2}[A-Z0-9]*[A-Z]$/, 'Invalid roll number prefix'),

  after: z.coerce
    .number()
    .int('after must be an integer')
    .min(0, 'after cannot be negative')
    .max(9999, 'after too large')
    .optional()
    .default(0),

  freshDays: z.coerce
    .number()
    .int('freshDays must be an integer')
    .min(1, 'freshDays must be at least 1')
    .max(3650, 'freshDays too large')
    .optional(),
});

export type CachedRollsQuery = z.infer<typeof cachedRollsQuerySchema>;

// ─── GET /api/results/rankings — query ────────────────────────────────────────

export const rankingsQuerySchema = z
  .object({
    scope: z.enum(['branch', 'year']),

    batch: z
      .string()
      .trim()
      .regex(/^\d{2}$/, 'Invalid batch year'),

    branch: optionalCleanLabel,

    programme: optionalCleanLabel,
  })
  .superRefine((data, ctx) => {
    if (data.scope === 'branch') {
      if (!data.branch) {
        ctx.addIssue({
          code: z.ZodIssueCode.custom,
          path: ['branch'],
          message: 'branch is required when scope is branch',
        });
      }
      if (!data.programme) {
        ctx.addIssue({
          code: z.ZodIssueCode.custom,
          path: ['programme'],
          message: 'programme is required when scope is branch',
        });
      }
    }
  });

export type RankingsQuery = z.infer<typeof rankingsQuerySchema>;
