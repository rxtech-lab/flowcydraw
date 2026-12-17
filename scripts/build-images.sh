#!/usr/bin/env bash
set -euo pipefail
source_url="https://github.com/${GITHUB_REPOSITORY:-rxtech-lab/flowcydraw}"
for service in api web; do
  context=web
  if [[ $service == api ]]; then context=web/api; fi
  docker build --label "org.opencontainers.image.source=$source_url" \
    --label "org.opencontainers.image.revision=${GITHUB_SHA:-local}" \
    --tag "flowcydraw-$service:ci" "$context"
done

network="flowcydraw-$$"
docker network create "$network"
cleanup() {
  for service in api web; do
    docker rm -f "$network-$service" || true
  done
  docker network rm "$network"
}
trap cleanup EXIT
docker run --rm flowcydraw-api:ci migrate
for service in api web; do
  port=8080
  path=/api/health
  if [[ $service == web ]]; then port=3000; path=/; fi
  docker run -d --name "$network-$service" --network "$network" --network-alias "$service" \
    -p "127.0.0.1::$port" "flowcydraw-$service:ci"
  address=$(docker port "$network-$service" "$port/tcp")
  curl -fsS --retry 12 --retry-delay 2 --retry-connrefused "http://$address$path" -o /dev/null || {
    docker logs "$network-$service"
    exit 1
  }
done
