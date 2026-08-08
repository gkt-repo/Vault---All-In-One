# ─────────────────────────────────────────────────────────────
# Stage 1: Builder — installs all deps, compiles TypeScript,
#           and generates the Prisma client for Alpine Linux.
# ─────────────────────────────────────────────────────────────
FROM node:20-alpine AS builder
RUN apk add --no-cache openssl
WORKDIR /app

# Copy dependency manifests first (better layer caching)
COPY package*.json ./
COPY prisma ./prisma/

# Install ALL dependencies (including devDependencies for compilation)
RUN npm ci

# Copy source code
COPY . .

# Generate Prisma client and compile TypeScript
RUN npx prisma generate
RUN npm run build

# ─────────────────────────────────────────────────────────────
# Stage 2: Runner — minimal production image
# ─────────────────────────────────────────────────────────────
FROM node:20-alpine AS runner
RUN apk add --no-cache openssl
WORKDIR /app

# Install production dependencies & prisma for migrations
COPY package*.json ./
RUN npm ci --omit=dev && npm install prisma@^5.16.0

# Copy compiled output and prisma artifacts from builder
COPY --from=builder /app/dist ./dist
COPY --from=builder /app/node_modules/.prisma ./node_modules/.prisma
COPY --from=builder /app/node_modules/@prisma ./node_modules/@prisma
COPY prisma ./prisma/

# Create a non-root user and set permissions
RUN addgroup -g 1001 -S nodejs && adduser -S apiuser -u 1001 -G nodejs
RUN chown -R apiuser:nodejs /app

USER apiuser

EXPOSE 3000

# Run database migrations then start the REST API server
CMD ["sh", "-c", "npx prisma migrate deploy && node dist/server.js"]
