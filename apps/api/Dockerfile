FROM node:24.15.0-bookworm-slim AS build
WORKDIR /app
COPY package.json package-lock.json .npmrc ./
COPY apps/api/package.json apps/api/package.json
RUN --mount=type=cache,target=/root/.npm,sharing=locked npm ci --no-audit --fetch-timeout=30000 --fetch-retries=2
COPY apps/api apps/api
RUN npm run build

FROM node:24.15.0-bookworm-slim AS dependencies
WORKDIR /app
COPY package.json package-lock.json .npmrc ./
COPY apps/api/package.json apps/api/package.json
RUN --mount=type=cache,target=/root/.npm,sharing=locked npm ci --omit=dev --ignore-scripts --no-audit --prefer-offline --fetch-timeout=30000 --fetch-retries=2

FROM node:24.15.0-bookworm-slim
WORKDIR /app
ENV NODE_ENV=production
COPY --from=dependencies /app/node_modules ./node_modules
COPY --from=build /app/apps/api/dist ./apps/api/dist
# Embedded DejaVu Sans fonts (Vietnamese PDF exports); resolved at ../../assets/fonts relative to dist/exports.
COPY --from=build /app/apps/api/assets ./apps/api/assets
USER node
EXPOSE 3000
CMD ["node", "apps/api/dist/main.js"]
