/**
 * Zod validation schemas (DTOs) for incoming API request bodies.
 *
 * These are the only entry points for external data — all inputs are
 * validated and sanitized before reaching the service or repository.
 */

import { z } from 'zod';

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
    .min(0)
    .max(10),

  grade: z
    .string()
    .min(1, 'Grade is required')
    .max(5, 'Grade value too long')
    .trim(),

  gradePoints: z
    .number({ invalid_type_error: 'Grade points must be a number' })
    .min(0)
    .max(100), // NITH Sub GP = credits × grade points (e.g. 4cr × 10 = 40)
});

export const cacheResultSchema = z.object({
  rollNo: z
    .string()
    .min(4, 'Roll number too short')
    .max(20, 'Roll number too long')
    .trim()
    .toUpperCase(),

  name: z
    .string()
    .min(1, 'Name is required')
    .max(200, 'Name too long')
    .trim(),

  /**
   * Branch as extracted from the result page. If absent, the server
   * will infer it from the roll number using the branch map.
   */
  branch: z.string().max(100).trim().optional(),

  /**
   * Programme as extracted from the result page. If absent, the server
   * will infer it from the roll number.
   */
  programme: z.string().max(100).trim().optional(),

  cgpa: z
    .number({ invalid_type_error: 'CGPA must be a number' })
    .min(0, 'CGPA cannot be negative')
    .max(10, 'CGPA cannot exceed 10'),

  sgpa: z
    .number({ invalid_type_error: 'SGPA must be a number' })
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
    .max(20, 'Too many subjects (max 20)'),

  pastSemesters: z
    .array(
      z.object({
        semester: z.number().int().min(1).max(12),
        sgpa: z.number().min(0).max(10),
        cgpa: z.number().min(0).max(10),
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
    .toUpperCase(),
});

export type RollNoParam = z.infer<typeof rollNoParamSchema>;
