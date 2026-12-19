#!/bin/bash
set -euo pipefail
if [[ -n "${CI_ARCHIVE_PATH:-}" ]]; then
  app="$CI_ARCHIVE_PATH/Products/Applications/FlowcyDraw.app"
  if [[ -d "$app" ]]; then
    "$CI_PRIMARY_REPOSITORY_PATH/scripts/check-welcome.sh" "$app"
  fi
  if [[ -d "$app/Contents" ]]; then
    # Check content even when the cloud archive hasn't been signed for distribution yet.
    "$CI_PRIMARY_REPOSITORY_PATH/scripts/check-mac-store.py" --unsigned "$app"
  fi
  if [[ -d "$app/AppClips" ]]; then
    "$CI_PRIMARY_REPOSITORY_PATH/scripts/measure-clip.sh" "$app/AppClips/FlowcyDrawAppClip.app"
    test -d "$app/PlugIns/QuickLookMobile.appex"
  fi
fi
