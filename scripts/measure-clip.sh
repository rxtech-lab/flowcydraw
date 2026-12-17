#!/bin/bash
set -euo pipefail
test -x "$1/FlowcyDrawAppClip"
bytes=$(find "$1" -type f -exec stat -f '%z' {} + | awk '{n+=$1} END{print n}')
echo "Unthinned App Clip contents $bytes bytes"
if find "$1" -iname '*Welcome*' -o -iname '*RxAgentSDK*' | grep -q .; then exit 1; fi
test "$bytes" -le 15000000
