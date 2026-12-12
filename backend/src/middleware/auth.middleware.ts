/**
 * API key authentication middleware for privileged and write endpoints.
 */

import { createHash, timingSafeEqual } from 'crypto';
import { NextFunction, Request, RequestHandler, Response } from 'express';
import { env } from '../config/env';

function extractApiKey(req: Request): string | undefined {
  const headerKey = req.headers['x-api-key'];
  if (typeof headerKey === 'string' && headerKey.trim().length > 0) {
    return headerKey.trim();
  }
  const auth = req.headers.authorization;
  if (typeof auth === 'string' && auth.toLowerCase().startsWith('bearer ')) {
    const token = auth.slice(7).trim();
    if (token.length > 0) return token;
  }
  return undefined;
}

function keysMatch(provided: string, expected: string): boolean {
  const a = createHash('sha256').update(provided).digest();
  const b = createHash('sha256').update(expected).digest();
  return timingSafeEqual(a, b);
}

/**
 * Protects admin endpoints cleanly: fails closed when ADMIN_API_KEY is unset.
 */
export function requireAdminKey(
  req: Request,
  res: Response,
  next: NextFunction,
): void {
  const expected = env.ADMIN_API_KEY;
  if (!expected) {
    res.status(503).json({
      success: false,
      error: 'Admin endpoints are disabled (ADMIN_API_KEY not configured).',
    });
    return;
  }
  const provided = extractApiKey(req);
  if (!provided || !keysMatch(provided, expected)) {
    res.status(401).json({
      success: false,
      error: 'Unauthorized: invalid or missing admin API key.',
    });
    return;
  }
  next();
}

/**
 * Optional write protection for /api/results write routes when RESULT_API_KEY
 * is configured on the server; passes through when unset for compatibility.
 */
export const requireResultWriteKey: RequestHandler = (
  req: Request,
  res: Response,
  next: NextFunction,
): void => {
  const expected = env.RESULT_API_KEY;
  if (!expected) {
    next();
    return;
  }
  const provided = extractApiKey(req);
  if (!provided || !keysMatch(provided, expected)) {
    res.status(401).json({
      success: false,
      error: 'Unauthorized: invalid or missing API key.',
    });
    return;
  }
  next();
};
