# Project Notes & Preferences

## Deferred: `RESULT_API_KEY` Write Protection
- **Status:** Deferred by user preference (do not enable proactively on the OCI backend yet).
- **Context:** `RESULT_API_KEY` is currently unset in `~/nith_result_api/.env` on OCI, so `POST /api/results/cache` and `POST /api/results/:rollNo/refresh` remain publicly writable (`backend/src/middleware/auth.middleware.ts`).
- **Rollout plan when ready:**
  1. Enable HTTPS first (see backlog below) so `x-api-key` is never sent over plaintext HTTP.
  2. Build and release the Flutter app with `--dart-define=BACKEND_API_KEY=<key>` (read in `lib/features/college/result_api_service.dart`). Note: a shared key embedded in an APK is extractable — it stops casual abuse, not determined attackers.
  3. After users adopt that build, set `RESULT_API_KEY=<key>` in `~/nith_result_api/.env` on OCI and run `docker compose up -d api`.

## Deferred: Security Audit Backlog (2026-12-31)
- **Status:** Marked to fix later (do not modify proactively until requested).

### High
1. **Unauthenticated public write & delete endpoints** — `backend/src/middleware/auth.middleware.ts`
   - Covered by **Deferred: `RESULT_API_KEY` Write Protection** above (`POST /api/results/cache` and `POST /api/results/:rollNo/refresh` are publicly writable).
2. **Rate-limit bypass via spoofed `X-Forwarded-For`** — `backend/docker-compose.yml`, `backend/src/app.ts`
   - `api` exposes port `3001` directly while defaulting `TRUST_PROXY=1`. Clients connecting directly can spoof `X-Forwarded-For` to bypass `generalLimiter`, `cacheLimiter`, `refreshLimiter`, and `adminLimiter`.
   - **Fix:** Set `TRUST_PROXY=false` in `.env` while exposing `:3001` directly; switch back to `TRUST_PROXY=1` only once bound behind Caddy (`127.0.0.1:3001:3000`).
3. **Plaintext HTTP to the backend API** — `lib/features/college/result_api_service.dart`
   - Defaults to `http://132.226.186.196:3001/api/results` with no TLS, allowing MITM interception/tampering.
   - **Fix:** Put Caddy + domain HTTPS in front of `api` before rolling out `BACKEND_API_KEY`.

### Medium
4. **Client-supplied `branch`/`programme` trusted on cache writes** — `backend/src/modules/results/result.repository.ts`
   - `upsertStudent` only infers `branch`/`programme` from `rollNo` when omitted or `'Unknown'`, allowing a malicious `POST /api/results/cache` to file a `B.Tech` roll under `'M.Tech'` (or vice versa) and manipulate rankings.
   - **Fix:** Prefer `parseRollNumber(dto.rollNo)` whenever it resolves to a known programme/branch instead of trusting client values.
5. **Unrestricted WebView JS on cleartext NITH portal** — `lib/features/college/result_webview_screen.dart`
   - `results.nith.ac.in` itself requires HTTP (`lib/features/college/college_models.dart`), so a MITM could inject JS into that WebView. Impact is limited to posting data to `ResultExtractor` (which overwrites `data['rollNo'] = widget.rollNumber` and validates payloads with Zod).

### Low / Informational
6. **Public bulk read of student records & grades** — `backend/src/modules/results/result.router.ts`
   - `GET /api/results/rankings`, `GET /api/results/cached-rolls`, and `GET /api/results/:rollNo` require no auth and return names, roll numbers, CGPAs, and subjects (consistent with the public NITH portal, though easy to scrape). Repeated `/rankings` calls (up to `5000` rows) can also consume bandwidth/CPU while `TRUST_PROXY=1` allows rate-limit bypass.
7. **Default `POSTGRES_PASSWORD=changeme` fallback** — `backend/docker-compose.yml`
   - Overridden by `backend/deploy-oci.sh`; safe as long as `.env` sets a strong password.
