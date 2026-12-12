/**
 * Admin Router — privileged endpoints.
 *
 * Endpoints:
 *   POST /api/admin/recompute-ranks — triggers an admin data refresh
 *
 * These endpoints should be protected by an API key or IP allowlist in
 * production. For now, the strict adminLimiter provides basic protection.
 */

import { Router, Request, Response } from 'express';
import { adminService } from './admin.service';
import { requireAdminKey } from '../../middleware/auth.middleware';
import { adminLimiter } from '../../middleware/rateLimit.middleware';

export const adminRouter = Router();

// ─── POST /api/admin/recompute-ranks ─────────────────────────────────────────
adminRouter.post(
  '/recompute-ranks',
  adminLimiter,
  requireAdminKey,
  async (_req: Request, res: Response): Promise<void> => {
    const result = await adminService.recomputeRanks();
    res.json(result);
  },
);
