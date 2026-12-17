FROM golang:1.26.3-bookworm AS go
FROM node:22.19.0-bookworm-slim AS build
WORKDIR /draw
COPY --from=go /usr/local/go /usr/local/go
COPY --from=go /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/
ENV PATH="/usr/local/go/bin:${PATH}"
COPY go.mod go.sum ./
RUN go mod download
COPY package.json package-lock.json ./
COPY scripts ./scripts
RUN npm ci --no-audit --no-fund
COPY . .
ENV NEXT_TELEMETRY_DISABLED=1 BUILD_STANDALONE=1
RUN CGO_ENABLED=0 go build -trimpath -o /migrate ./cmd/migrate
RUN npm run build
FROM node:22.19.0-bookworm-slim
WORKDIR /draw
ENV NODE_ENV=production NEXT_TELEMETRY_DISABLED=1 HOSTNAME=0.0.0.0 LOCAL_DATABASE_PATH=/data/flowcydraw.db
RUN mkdir /data && chown 65532:65532 /data
COPY --from=go /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/
COPY --from=build /migrate /draw/migrate
COPY --from=build --chown=node:node /draw/.next/standalone ./
COPY --from=build --chown=node:node /draw/.next/static ./.next/static
COPY --from=build --chown=node:node /draw/public ./public
USER 65532:65532
EXPOSE 3000
CMD ["node","server.js"]
