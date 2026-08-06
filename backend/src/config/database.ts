/**
 * Prisma client singleton.
 *
 * A single PrismaClient instance is reused across the entire application.
 * During development, the global object is used to prevent creating a new
 * instance on every hot reload (which would exhaust database connections).
 */

import { PrismaClient } from '@prisma/client';
import { env } from './env';

declare global {
  // eslint-disable-next-line no-var
  var __prisma: PrismaClient | undefined;
}

const prisma: PrismaClient =
  globalThis.__prisma ??
  new PrismaClient({
    log:
      env.NODE_ENV === 'development'
        ? ['query', 'error', 'warn']
        : ['error'],
  });

// Preserve the instance across module reloads in development
if (env.NODE_ENV !== 'production') {
  globalThis.__prisma = prisma;
}

export default prisma;
