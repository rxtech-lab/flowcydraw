#!/usr/bin/env bash
set -euo pipefail
source_url="https://github.com/${GITHUB_REPOSITORY:-rxtech-lab/flowcydraw}"
docker build --label "org.opencontainers.image.source=$source_url" \
  --label "org.opencontainers.image.revision=${GITHUB_SHA:-local}" \
  --tag flowcydraw-web:ci web

name="flowcydraw-web-$$"
docker run --rm flowcydraw-web:ci /draw/migrate
docker run -d --name "$name" -p "127.0.0.1::3000" flowcydraw-web:ci
trap 'docker rm -f "$name"' EXIT
address=$(docker port "$name" 3000/tcp)
for path in / /api/health; do
  curl -fsS --retry 12 --retry-delay 2 --retry-all-errors --max-time 10 "http://$address$path" -o /dev/null || {
    docker logs "$name"
    exit 1
  }
done
