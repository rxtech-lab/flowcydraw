#!/bin/bash
set -euo pipefail
cd "$CI_PRIMARY_REPOSITORY_PATH/ios"
swift package resolve
swift test
