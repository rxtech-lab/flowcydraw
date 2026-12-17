#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../web/public/Welcome"
M="${MOTIONSWIFT:-$HOME/Desktop/rxlab/MotionSwift/.build/release/motionswift}"
"$M" check --project . --entry src/index.tsx
