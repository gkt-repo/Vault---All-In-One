# Project Notes & Preferences

## Deferred: `RESULT_API_KEY` Write Protection
- **Status:** Deferred by user preference (do not enable proactively on the OCI backend yet).
- **Context:** `RESULT_API_KEY` is currently unset in `~/nith_result_api/.env` on OCI, so `POST /api/results/cache` and `POST /api/results/:rollNo/refresh` remain publicly writable (`backend/src/middleware/auth.middleware.ts`).
- **Rollout plan when ready:**
  1. Build and release the Flutter app with `--dart-define=BACKEND_API_KEY=<key>` (read in `lib/features/college/result_api_service.dart`).
  2. After users adopt that build, set `RESULT_API_KEY=<key>` in `~/nith_result_api/.env` on OCI and run `docker compose up -d api`.
