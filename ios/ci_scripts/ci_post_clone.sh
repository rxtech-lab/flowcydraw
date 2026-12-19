#!/bin/bash
set -euo pipefail
# Xcode Cloud cannot prompt to trust SwiftTermBuildInfoPlugin; Xcode's key spells it Validatation.
defaults write com.apple.dt.Xcode IDESkipPackagePluginFingerprintValidatation -bool YES
cd "$CI_PRIMARY_REPOSITORY_PATH/ios"
# Match the direct download's version across both apps, Quick Look and the App Clip.
if [[ ${CI_TAG:-} =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  [[ ${CI_BUILD_NUMBER:-} =~ ^[0-9]+$ ]] || exit 1
  echo "Building ${CI_TAG#v} ($CI_BUILD_NUMBER)"
  sed -i '' -e "s/MARKETING_VERSION = .*;/MARKETING_VERSION = ${CI_TAG#v};/" \
    -e "s/CURRENT_PROJECT_VERSION = .*;/CURRENT_PROJECT_VERSION = $CI_BUILD_NUMBER;/" \
    FlowcyDraw.xcodeproj/project.pbxproj
fi
swift package resolve
swift test
