#!/bin/bash
set -euo pipefail
# Xcode Cloud cannot prompt to trust SwiftTermBuildInfoPlugin; Xcode's key spells it Validatation.
defaults write com.apple.dt.Xcode IDESkipPackagePluginFingerprintValidatation -bool YES
cd "$CI_PRIMARY_REPOSITORY_PATH/ios"
swift package resolve
swift test
