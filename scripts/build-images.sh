#!/usr/bin/env bash
set -euo pipefail
source_url="https://github.com/${GITHUB_REPOSITORY:-rxtech-lab/flowcydraw}"
docker build --label "org.opencontainers.image.source=$source_url" \
  --label "org.opencontainers.image.revision=${GITHUB_SHA:-local}" \
  --tag flowcydraw-web:ci web

name="flowcydraw-web-$$"
network="flowcydraw-$$"
docker network create "$network"
cleanup() {
  docker rm -f "$name" "$network-api" || true
  docker network rm "$network"
}
trap cleanup EXIT
if [[ -f web/api/Dockerfile ]]; then
  docker build --label "org.opencontainers.image.source=$source_url" \
    --label "org.opencontainers.image.revision=${GITHUB_SHA:-local}" \
    --tag flowcydraw-api:ci web/api
  docker run --rm flowcydraw-api:ci migrate
  docker run -d --name "$network-api" --network "$network" --network-alias api flowcydraw-api:ci
else
  docker run --rm -e LOCAL_DATABASE_PATH=/data/test.db flowcydraw-web:ci /draw/migrate
fi
docker run -d --name "$name" --network "$network" -e LOCAL_DATABASE_PATH=/data/test.db \
  -p "127.0.0.1::3000" flowcydraw-web:ci
address=$(docker port "$name" 3000/tcp)
for path in / /api/health; do
  curl -fsS --retry 12 --retry-delay 2 --retry-all-errors --max-time 10 "http://$address$path" -o /dev/null || {
    docker logs "$name"
    exit 1
  }
done
