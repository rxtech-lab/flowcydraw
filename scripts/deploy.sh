#!/usr/bin/env bash
set -euo pipefail
tag=${1:?Pass vMAJOR.MINOR.PATCH}
[[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 2
namespace=flowcydraw
job="flowcydraw-migrate-${tag//./-}"
migration=$(ruby scripts/render-release.rb "$tag" migration)
services=$(ruby scripts/render-release.rb "$tag" services)
deployments=$(ruby scripts/render-release.rb "$tag" deployments)
[[ -n "$deployments" ]]
if [[ ${2:-} == --dry-run ]]; then
  printf '%s\n---\n%s\n' "$migration" "$services"
  exit 0
fi
[[ ${2:-} == --apply ]] || exit 2
cluster=(kubectl --namespace "$namespace")
"${cluster[@]}" get secret flowcydraw-config flowcydraw-tls -o name
"${cluster[@]}" apply -f - <<< "$migration"
"${cluster[@]}" wait --for=condition=complete "job/$job" --timeout=300s
"${cluster[@]}" apply -f - <<< "$services"
for service in $deployments; do
  "${cluster[@]}" rollout status "deployment/$service" --timeout=300s
done
