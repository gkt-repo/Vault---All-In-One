/**
 * Server entry point.
 *
 * Connects to the database (via Prisma), then starts the HTTP server.
 * Graceful shutdown is handled on SIGTERM and SIGINT.
 */

import { app } from './app';
import { env } from './config/env';
import prisma from './config/database';
import { logger } from './utils/logger';

async function bootstrap(): Promise<void> {
  // Verify database connection before accepting traffic
  try {
    await prisma.$connect();
    logger.info('✅ Database connected');
  } catch (error) {
    logger.error('❌ Failed to connect to the database', { error });
    process.exit(1);
  }

  const server = app.listen(env.PORT, () => {
    logger.info(`🚀 NITH Result API running`, {
      port: env.PORT,
      env:  env.NODE_ENV,
    });
    if (env.NODE_ENV === 'production' && !env.RESULT_API_KEY) {
      logger.warn(
        'RESULT_API_KEY is unset in production; result write/refresh routes are publicly writable. Set RESULT_API_KEY once app builds ship with BACKEND_API_KEY.',
      );
    }
  });

  // ── Graceful shutdown ───────────────────────────────────────────────────────

  async function shutdown(signal: string): Promise<void> {
    logger.info(`Received ${signal}. Shutting down gracefully…`);
    server.close(async () => {
      await prisma.$disconnect();
      logger.info('Database disconnected. Goodbye.');
      process.exit(0);
    });

    // Force exit after 10 seconds if the server hasn't closed
    setTimeout(() => {
      logger.warn('Forcing exit after 10s timeout');
      process.exit(1);
    }, 10_000);
  }

  process.on('SIGTERM', () => shutdown('SIGTERM'));
  process.on('SIGINT',  () => shutdown('SIGINT'));
}

bootstrap();
