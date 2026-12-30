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

/**
 * Standard limiter for all GET endpoints.
 * Default: 800 requests per 15 minutes per IP (sized for shared campus NAT IPs).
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
 * Decoupled from RATE_LIMIT_MAX so raising read limits does not widen writes.
 * Default: 60 requests per 15 minutes per IP.
 */
export const cacheLimiter = rateLimit({
  windowMs: env.RATE_LIMIT_WINDOW_MS,
  max: env.CACHE_RATE_LIMIT_MAX,
  standardHeaders: true,
  legacyHeaders: false,
  message: {
    success: false,
    error: 'Too many cache submissions. Please try again later.',
  },
});

/**
 * Stricter limiter for cache invalidation (POST /api/results/:rollNo/refresh).
 * Prevents abusive cache thrashing.
 */
export const refreshLimiter = rateLimit({
  windowMs: env.RATE_LIMIT_WINDOW_MS,
  max: Math.max(5, Math.min(20, Math.ceil(env.RATE_LIMIT_MAX * 0.2))),
  standardHeaders: true,
  legacyHeaders: false,
  message: {
    success: false,
    error: 'Too many refresh requests. Please try again later.',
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
