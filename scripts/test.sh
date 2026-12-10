#!/bin/bash
# Builds the app and runs the offline balance parser / signing checks (no network, no keys).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/build_app.sh"
"$ROOT/dist/DisplayKeep.app/Contents/MacOS/DisplayKeep" --balance-test
