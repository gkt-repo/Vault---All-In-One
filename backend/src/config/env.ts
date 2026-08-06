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

  /** Rate limit: max requests per window per IP (default 100). */
  RATE_LIMIT_MAX: z
    .string()
    .default('100')
    .transform(Number),

  LOG_LEVEL: z
    .enum(['error', 'warn', 'info', 'debug'])
    .default('info'),

  /**
   * CORS allowed origins. Use '*' to allow all, or a comma-separated list.
   * Flutter apps do not send an Origin header so '*' is safe for mobile-only APIs.
   */
  CORS_ORIGIN: z.string().default('*'),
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
