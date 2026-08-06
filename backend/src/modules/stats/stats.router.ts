/**
 * Statistics Router.
 *
 * Endpoints:
 *   GET /api/statistics — returns aggregate analytics data
 */

import { Router, Request, Response } from 'express';
import { statsService } from './stats.service';
import { generalLimiter } from '../../middleware/rateLimit.middleware';

export const statsRouter = Router();

// ─── GET /api/statistics ──────────────────────────────────────────────────────
statsRouter.get(
  '/',
  generalLimiter,
  async (_req: Request, res: Response): Promise<void> => {
    const stats = await statsService.getStatistics();
    res.json(stats);
  },
);
