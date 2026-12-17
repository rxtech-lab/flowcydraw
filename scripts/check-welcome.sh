#!/bin/bash
set -euo pipefail
app="${1:?Pass the full FlowcyDraw.app path}"
resources="$app"
bundleResources=""
if [[ -d "$app/Contents/Resources" ]]; then
  resources="$app/Contents/Resources"
  bundleResources="/Contents/Resources"
fi

# Missing resources still allow the app to launch with the static fallback.
sourceDir="$(cd "$(dirname "$0")/../web/public/Welcome" && pwd)"
for file in "$sourceDir/src/index.tsx" "$sourceDir"/public/*.png; do
  cmp "$file" "$resources/Welcome/${file#"$sourceDir"/}"
done
portable="$resources/MotionSwift_MotionPortable.bundle$bundleResources/JavaScript"
runtime="$resources/MotionSwift_MotionRuntime.bundle$bundleResources/JavaScript"
for path in "$portable"/{portable.js,vendor.js,vendor.json,map-stack.js} "$runtime"/{engine.js,globals.js}; do
  if [[ ! -s "$path" ]]; then
    echo "Missing MotionSwift resource $path" >&2
    exit 1
  fi
done
echo "Verified offline MotionSwift welcome resources in $app"
