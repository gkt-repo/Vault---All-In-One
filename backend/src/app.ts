/**
 * Express application setup.
 *
 * Configures middleware, registers all routes, and attaches the
 * global error handler. The server binding (listen) happens in server.ts
 * so this file can be imported by tests without starting a real server.
 */

import 'express-async-errors'; // patches Express to catch async errors
import express, { Request, Response } from 'express';
import cors from 'cors';
import helmet from 'helmet';
import { env } from './config/env';
import { errorMiddleware } from './middleware/error.middleware';
import { resultRouter } from './modules/results/result.router';
import { adminRouter } from './modules/admin/admin.router';
import { statsRouter } from './modules/stats/stats.router';
import { logger } from './utils/logger';

export const app = express();

// Trust upstream reverse proxy hops when configured (e.g. Caddy / Render)
// so req.ip and express-rate-limit identify real client IPs accurately.
app.set('trust proxy', env.TRUST_PROXY);

// ─── Security & parsing middleware ────────────────────────────────────────────

// Helmet sets secure HTTP headers
app.use(helmet());

// CORS — Flutter mobile apps don't send Origin headers but the header
// is still useful for future web dashboard access.
app.use(
  cors({
    origin: env.CORS_ORIGIN === '*' ? '*' : env.CORS_ORIGIN.split(',').map((o) => o.trim()),
    methods: ['GET', 'POST', 'OPTIONS'],
  }),
);

// JSON body parser (max 1 MB to prevent body-bomb attacks)
app.use(express.json({ limit: '1mb' }));

// Log every incoming request in development
if (env.NODE_ENV === 'development') {
  app.use((req, _res, next) => {
    logger.debug(`${req.method} ${req.path}`, { query: req.query });
    next();
  });
}

// ─── Health check ─────────────────────────────────────────────────────────────

app.get('/health', (_req: Request, res: Response) => {
  res.json({ status: 'ok', timestamp: new Date().toISOString() });
});

// ─── API Routes ───────────────────────────────────────────────────────────────

app.use('/api/results',    resultRouter);
app.use('/api/admin',      adminRouter);
app.use('/api/statistics', statsRouter);

// ─── 404 handler ─────────────────────────────────────────────────────────────

app.use((_req: Request, res: Response) => {
  res.status(404).json({ success: false, error: 'Route not found.' });
});

// ─── Global error handler (must be last) ─────────────────────────────────────

app.use(errorMiddleware);
