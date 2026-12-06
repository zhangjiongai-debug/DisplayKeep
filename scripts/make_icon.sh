#!/bin/bash
# Render Resources/AppIcon.icns from scripts/make_icon.swift (no binary source).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$ROOT/.build/icon"
ICONSET="$WORK/AppIcon.iconset"
MASTER="$WORK/AppIcon-1024.png"

rm -rf "$WORK"
mkdir -p "$ICONSET"

swift "$ROOT/scripts/make_icon.swift" "$MASTER"

for pair in "16 16" "32 16@2x" "32 32" "64 32@2x" "128 128" "256 128@2x" "256 256" "512 256@2x" "512 512" "1024 512@2x"; do
    set -- $pair
    px="$1"
    name="$2"
    sips -z "$px" "$px" "$MASTER" --out "$ICONSET/icon_${name}.png" >/dev/null
done

iconutil -c icns "$ICONSET" -o "$ROOT/Resources/AppIcon.icns"
echo "Wrote Resources/AppIcon.icns"
