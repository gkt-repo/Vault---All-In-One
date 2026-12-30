/**
 * Environment variable validation using Zod.
 *
 * This module is the single source of truth for all env vars.
 * The server will not start if required variables are missing or malformed.
 * Import `env` anywhere in the codebase instead of reading process.env directly.
 */

import 'dotenv/config';
import { z } from 'zod';

const envSchema = z.object({
  NODE_ENV: z
    .enum(['development', 'production', 'test'])
    .default('development'),

  PORT: z
    .string()
    .default('3000')
    .transform(Number)
    .refine((n) => n > 0 && n < 65536, 'PORT must be a valid port number'),

  DATABASE_URL: z.string().min(1, 'DATABASE_URL is required'),

  /** Rate limit: time window in milliseconds (default 15 minutes). */
  RATE_LIMIT_WINDOW_MS: z
    .string()
    .default('900000')
    .transform(Number),

  /** Rate limit: max GET requests per window per IP (default 800). */
  RATE_LIMIT_MAX: z
    .string()
    .default('800')
    .transform(Number)
    .refine(
      (n) => Number.isInteger(n) && n > 0,
      'RATE_LIMIT_MAX must be a positive integer',
    ),

  /** Rate limit: max POST /api/results/cache writes per window per IP (default 60). */
  CACHE_RATE_LIMIT_MAX: z
    .string()
    .default('60')
    .transform(Number)
    .refine(
      (n) => Number.isInteger(n) && n > 0,
      'CACHE_RATE_LIMIT_MAX must be a positive integer',
    ),

  LOG_LEVEL: z
    .enum(['error', 'warn', 'info', 'debug'])
    .default('info'),

  /**
   * CORS allowed origins. Use '*' to allow all, or a comma-separated list.
   * Flutter apps do not send an Origin header so '*' is safe for mobile-only APIs.
   */
  CORS_ORIGIN: z.string().default('*'),

  /**
   * Express 'trust proxy' setting. Set to '1' behind a single reverse proxy
   * (Caddy / Render / Nginx), 'true' for multi-hop, or 'false' when direct.
   */
  TRUST_PROXY: z
    .string()
    .default('false')
    .transform((val): boolean | number | string => {
      const normalized = val.trim().toLowerCase();
      if (normalized === 'true') return true;
      if (normalized === 'false' || normalized === '') return false;
      const hops = Number(normalized);
      if (Number.isInteger(hops) && hops >= 0) return hops;
      return val.trim();
    }),

  /** Optional shared secret protecting POST /api/results write routes. */
  RESULT_API_KEY: z
    .string()
    .optional()
    .transform((v) => (v && v.trim().length > 0 ? v.trim() : undefined)),

  /** Secret key required for /api/admin/* endpoints. */
  ADMIN_API_KEY: z
    .string()
    .optional()
    .transform((v) => (v && v.trim().length > 0 ? v.trim() : undefined)),
});

export type Env = z.infer<typeof envSchema>;

function validateEnv(): Env {
  const result = envSchema.safeParse(process.env);
  if (!result.success) {
    console.error('❌ Invalid or missing environment variables:');
    console.error(JSON.stringify(result.error.format(), null, 2));
    process.exit(1);
  }
  return result.data;
}

/** Validated, typed environment variables. Import this instead of process.env. */
export const env = validateEnv();
