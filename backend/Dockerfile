# ─────────────────────────────────────────────────────────────
# Stage 1: Builder — installs all deps, compiles TypeScript,
#           and generates the Prisma client for the target OS.
# ─────────────────────────────────────────────────────────────
FROM node:20-alpine AS builder
WORKDIR /app

# Copy dependency manifests first (better layer caching)
COPY package*.json ./
COPY prisma ./prisma/

# Install ALL dependencies (including devDependencies for compilation)
RUN npm ci

# Generate Prisma client (platform-specific, so must run in builder)
RUN npx prisma generate

# Copy source and compile TypeScript
COPY . .
RUN npm run build

# ─────────────────────────────────────────────────────────────
# Stage 2: Runner — minimal production image
# ─────────────────────────────────────────────────────────────
FROM node:20-alpine AS runner
WORKDIR /app

# Install only production dependencies
COPY package*.json ./
RUN npm ci --omit=dev

# Copy compiled output from builder
COPY --from=builder /app/dist ./dist

# Copy Prisma schema + generated client (needed at runtime)
COPY --from=builder /app/node_modules/.prisma ./node_modules/.prisma
COPY prisma ./prisma/

# Create a non-root user for security
RUN addgroup -g 1001 -S nodejs && adduser -S apiuser -u 1001 -G nodejs
USER apiuser

EXPOSE 3000

# Run migrations then start the server
CMD ["sh", "-c", "npx prisma migrate deploy && node dist/server.js"]
