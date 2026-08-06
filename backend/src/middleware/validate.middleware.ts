/**
 * Request validation middleware factory.
 *
 * Takes a Zod schema and returns an Express middleware that validates
 * a part of the request (body, params, or query) against that schema.
 * If validation fails, it throws a ZodError which is caught by
 * the global error middleware and returned as a 400 response.
 */

import { NextFunction, Request, Response } from 'express';
import { ZodSchema } from 'zod';

type RequestPart = 'body' | 'params' | 'query';

/**
 * Returns an Express middleware that validates request[part] against schema.
 * On success, req[part] is replaced with the parsed (and coerced) value.
 * On failure, throws ZodError → caught by errorMiddleware → 400 response.
 */
export function validate(schema: ZodSchema, part: RequestPart = 'body') {
  return (req: Request, _res: Response, next: NextFunction): void => {
    // parse() throws ZodError on failure, which express-async-errors forwards
    // to the next error handler automatically.
    const parsed = schema.parse(req[part]);
    // Replace the raw value with the parsed (sanitized/coerced) version
    // so downstream handlers receive clean data.
    (req as unknown as Record<string, unknown>)[part] = parsed;
    next();
  };
}
