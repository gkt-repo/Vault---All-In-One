/**
 * Results Router — Express routes for the results module.
 *
 * Endpoints:
 *   GET  /api/results/cached-rolls     — Bulk cache-index lookup by prefix
 *   GET  /api/results/rankings         — Ranked leaderboard by branch or year
 *   GET  /api/results/:rollNo          — Cache check (cached? return data; else NITH signal)
 *   POST /api/results/cache            — Flutter submits parsed result for storage
 *   POST /api/results/:rollNo/refresh  — Force-clear cache for a roll number
 */

import { Router, Request, Response } from 'express';
import { resultService } from './result.service';
import { requireResultWriteKey } from '../../middleware/auth.middleware';
import { validate } from '../../middleware/validate.middleware';
import {
  cacheLimiter,
  generalLimiter,
  refreshLimiter,
} from '../../middleware/rateLimit.middleware';
import {
  cachedRollsQuerySchema,
  cacheResultSchema,
  rankingsQuerySchema,
  rollNoParamSchema,
} from './result.dto';

export const resultRouter = Router();

// ─── GET /api/results/cached-rolls ────────────────────────────────────────────
/**
 * Bulk cache-index endpoint.
 *
 * Returns all cached roll numbers matching `prefix` with serial > `after`,
 * allowing clients to skip cached rolls in a single request instead of calling
 * GET /api/results/:rollNo once per roll number.
 *
 * Must be registered BEFORE `/:rollNo` so Express doesn't capture it as a param.
 */
resultRouter.get(
  '/cached-rolls',
  generalLimiter,
  validate(cachedRollsQuerySchema, 'query'),
  async (req: Request, res: Response): Promise<void> => {
    const { prefix, after, freshDays } =
      req.query as unknown as import('./result.dto').CachedRollsQuery;
    const result = await resultService.getCachedRolls(prefix, after, freshDays);
    res.json(result);
  },
);

// ─── GET /api/results/rankings ────────────────────────────────────────────────
/**
 * Cohort rankings endpoint.
 *
 * Returns all cached students ranked by CGPA descending for either:
 *   • scope=branch (requires batch, branch, programme)
 *   • scope=year   (requires batch; optional programme — B.Tech/Dual Degree/B.Arch share UG list, M.Tech separate)
 *
 * Must be registered BEFORE `/:rollNo` so Express doesn't capture it as a param.
 */
resultRouter.get(
  '/rankings',
  generalLimiter,
  validate(rankingsQuerySchema, 'query'),
  async (req: Request, res: Response): Promise<void> => {
    const query = req.query as unknown as import('./result.dto').RankingsQuery;
    const result = await resultService.getRankings(query);
    res.json(result);
  },
);

// ─── GET /api/results/:rollNo ─────────────────────────────────────────────────
/**
 * Cache check endpoint.
 *
 * Returns:
 *   200 { cached: true,  source: "CACHE", data: { ...student, rankings } }
 *   200 { cached: false, source: "NITH" }
 *
 * A 200 is always returned (even on cache miss) because a cache miss is not
 * an error — it just means Flutter should open the WebView.
 */
resultRouter.get(
  '/:rollNo',
  generalLimiter,
  validate(rollNoParamSchema, 'params'),
  async (req: Request, res: Response): Promise<void> => {
    const { rollNo } = req.params as { rollNo: string };
    const result = await resultService.checkCache(rollNo);
    res.json(result);
  },
);

// ─── POST /api/results/cache ──────────────────────────────────────────────────
/**
 * Cache write endpoint.
 *
 * Called by the Flutter app after the WebView's JS extractor parses the
 * result from the rendered NITH page. The backend validates the payload
 * with Zod and upserts the record into PostgreSQL.
 *
 * Body: CacheResultDto (validated by Zod middleware)
 *
 * Returns:
 *   201 { success: true, message: "...", rollNo: "..." }
 *   400 { success: false, error: "Validation failed", details: [...] }
 */
resultRouter.post(
  '/cache',
  cacheLimiter,
  requireResultWriteKey,
  validate(cacheResultSchema, 'body'),
  async (req: Request, res: Response): Promise<void> => {
    const dto = req.body as import('./result.dto').CacheResultDto;
    const result = await resultService.storeResult(dto);
    res.status(201).json(result);
  },
);

// ─── POST /api/results/:rollNo/refresh ───────────────────────────────────────
/**
 * Force-refresh endpoint.
 *
 * Clears the cached record so the next search re-fetches from NITH
 * via the WebView. The actual re-fetch is triggered by the client.
 *
 * Returns:
 *   200 { success: true, message: "..." }
 */
resultRouter.post(
  '/:rollNo/refresh',
  refreshLimiter,
  requireResultWriteKey,
  validate(rollNoParamSchema, 'params'),
  async (req: Request, res: Response): Promise<void> => {
    const { rollNo } = req.params as { rollNo: string };
    const result = await resultService.clearCache(rollNo);
    res.json(result);
  },
);
