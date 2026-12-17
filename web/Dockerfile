FROM node:22.19.0-bookworm-slim AS build
WORKDIR /draw
COPY package.json package-lock.json ./
COPY scripts ./scripts
RUN npm ci --no-audit --no-fund
COPY . .
ENV NEXT_TELEMETRY_DISABLED=1 BUILD_STANDALONE=1 API_URL=http://api:8080
RUN npm run build
FROM node:22.19.0-bookworm-slim
WORKDIR /draw
ENV NODE_ENV=production NEXT_TELEMETRY_DISABLED=1 HOSTNAME=0.0.0.0
COPY --from=build --chown=node:node /draw/.next/standalone ./
COPY --from=build --chown=node:node /draw/.next/static ./.next/static
COPY --from=build --chown=node:node /draw/public ./public
USER node
EXPOSE 3000
CMD ["node","server.js"]
