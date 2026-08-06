/**
 * Rate limiting middleware.
 *
 * Uses express-rate-limit to protect the API from abuse.
 * Limits are configurable via environment variables.
 *
 * Separate limiters are configured for:
 *   - General API routes (lenient)
 *   - Cache write endpoint (stricter — prevents flooding the database)
 */

import rateLimit from 'express-rate-limit';
import { env } from '../config/env';

/** Handler for when a client exceeds the rate limit. */
const rateLimitHandler = (
  _req: Parameters<typeof rateLimit>[0] extends { handler?: infer H } ? H : never,
): void => {
  // express-rate-limit calls this with (req, res, next, options)
  // We type it loosely to avoid repeating the full express types here.
  void _req; // used below via the default handler
};
void rateLimitHandler; // silence unused warning — we use the built-in handler

/**
 * Standard limiter for all GET endpoints.
 * Default: 100 requests per 15 minutes per IP.
 */
export const generalLimiter = rateLimit({
  windowMs: env.RATE_LIMIT_WINDOW_MS,
  max: env.RATE_LIMIT_MAX,
  standardHeaders: true,   // Return rate limit info in X-RateLimit-* headers
  legacyHeaders: false,
  message: {
    success: false,
    error: 'Too many requests. Please try again later.',
  },
});

/**
 * Stricter limiter for the POST /api/results/cache endpoint.
 * Prevents a single client from flooding the database.
 * Default: 30 requests per 15 minutes per IP.
 */
export const cacheLimiter = rateLimit({
  windowMs: env.RATE_LIMIT_WINDOW_MS,
  max: Math.ceil(env.RATE_LIMIT_MAX * 0.3),
  standardHeaders: true,
  legacyHeaders: false,
  message: {
    success: false,
    error: 'Too many cache submissions. Please try again later.',
  },
});

/**
 * Very strict limiter for admin endpoints.
 * Default: 10 requests per 15 minutes per IP.
 */
export const adminLimiter = rateLimit({
  windowMs: env.RATE_LIMIT_WINDOW_MS,
  max: 10,
  standardHeaders: true,
  legacyHeaders: false,
  message: {
    success: false,
    error: 'Too many admin requests.',
  },
});
