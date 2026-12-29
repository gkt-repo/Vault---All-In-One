/**
 * Global error handling middleware.
 *
 * Catches all errors thrown (or passed via next()) in Express route handlers.
 * Returns a consistent JSON error shape to the client.
 *
 * Must be registered LAST in the middleware chain (after all routes).
 */

import { NextFunction, Request, Response } from 'express';
import { ZodError } from 'zod';
import { logger } from '../utils/logger';

/** The JSON shape returned for all error responses. */
interface ErrorResponse {
  success: false;
  error: string;
  details?: unknown;
}

export function errorMiddleware(
  err: unknown,
  _req: Request,
  res: Response,
  _next: NextFunction,
): void {
  // ── Zod validation errors (from the validate middleware) ──────────────────
  if (err instanceof ZodError) {
    const details = err.errors.map((e) => ({
      field: e.path.join('.'),
      message: e.message,
    }));
    res.status(400).json({
      success: false,
      error: 'Validation failed',
      details,
    } satisfies ErrorResponse);
    return;
  }

  // ── Malformed JSON body (from express.json()) ─────────────────────────────
  if (
    err instanceof SyntaxError &&
    ((err as { status?: number }).status === 400 ||
      (err as { type?: string }).type === 'entity.parse.failed')
  ) {
    res.status(400).json({
      success: false,
      error: 'Invalid JSON payload.',
    } satisfies ErrorResponse);
    return;
  }

  // ── Standard JS Error ─────────────────────────────────────────────────────
  if (err instanceof Error) {
    logger.error('Unhandled error', { message: err.message, stack: err.stack });
    res.status(500).json({
      success: false,
      error: 'Internal server error',
    } satisfies ErrorResponse);
    return;
  }

  // ── Unknown / non-Error thrown value ─────────────────────────────────────
  logger.error('Unknown error thrown', { err });
  res.status(500).json({
    success: false,
    error: 'Internal server error',
  } satisfies ErrorResponse);
}
