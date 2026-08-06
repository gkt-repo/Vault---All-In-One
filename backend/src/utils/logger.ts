/**
 * Application-wide logger using Winston.
 *
 * In development:  pretty-printed, colourised output.
 * In production:   structured JSON (suitable for log aggregators like Loki / CloudWatch).
 */

import winston from 'winston';
import { env } from '../config/env';

const { combine, timestamp, errors, colorize, printf, json } = winston.format;

/** Pretty format used in development / terminal output. */
const devFormat = combine(
  colorize({ all: true }),
  timestamp({ format: 'HH:mm:ss' }),
  errors({ stack: true }),
  printf(({ timestamp, level, message, stack, ...meta }) => {
    const metaStr =
      Object.keys(meta).length > 0
        ? `\n${JSON.stringify(meta, null, 2)}`
        : '';
    const stackStr = stack ? `\n${stack}` : '';
    return `${timestamp} [${level}] ${message}${metaStr}${stackStr}`;
  }),
);

/** Structured JSON format used in production. */
const prodFormat = combine(
  timestamp(),
  errors({ stack: true }),
  json(),
);

export const logger = winston.createLogger({
  level: env.LOG_LEVEL,
  format: env.NODE_ENV === 'production' ? prodFormat : devFormat,
  transports: [new winston.transports.Console()],
  // Ensure unhandled rejections / exceptions are also logged
  exceptionHandlers: [new winston.transports.Console()],
  rejectionHandlers: [new winston.transports.Console()],
});
