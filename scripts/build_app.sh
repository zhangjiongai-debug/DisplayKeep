#!/bin/bash
# Build the Apple-silicon DisplayKeep.app bundle into dist/.
#
# Works with the Command Line Tools alone (no Xcode project needed):
#   ./scripts/build_app.sh
#
# CODESIGN_IDENTITY (optional) selects the fixed self-signed certificate; when
# unset the app is ad-hoc signed.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/.build/app"
DIST="$ROOT/dist"
APP_NAME="DisplayKeep"
APP="$DIST/$APP_NAME.app"
HELPER_NAME="com.displaykeep.app.helper"

# Sparkle 2 is fetched into .build/ (gitignored) and embedded in the app.
. "$ROOT/scripts/sparkle.sh"
ensure_sparkle

# The icon is generated from source so it can be tweaked without binary files.
if [ ! -f "$ROOT/Resources/AppIcon.icns" ]; then
    "$ROOT/scripts/make_icon.sh"
fi

rm -rf "$BUILD"
mkdir -p "$BUILD/module-cache" "$DIST"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Library/LaunchServices"

# Main app sources only (Helper has its own main).
SOURCES=$(find "$ROOT/Sources/App" -name '*.swift' | sort)

echo "Building arm64 app…"
TMPDIR="$BUILD" swiftc \
    -swift-version 5 -O -whole-module-optimization \
    -module-name "$APP_NAME" \
    -module-cache-path "$BUILD/module-cache" \
    -target arm64-apple-macos13.0 \
    -framework AppKit -framework IOKit -framework ServiceManagement \
    -framework Security -framework Sparkle \
    -F "$SPARKLE_ROOT" \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    $SOURCES -o "$APP/Contents/MacOS/$APP_NAME"

chmod +x "$APP/Contents/MacOS/$APP_NAME"

echo "Building arm64 privileged helper…"
TMPDIR="$BUILD" swiftc \
    -swift-version 5 -O -whole-module-optimization \
    -module-name DisplayKeepHelper \
    -module-cache-path "$BUILD/module-cache" \
    -target arm64-apple-macos13.0 \
    -framework Foundation \
    "$ROOT/Sources/Helper/main.swift" \
    -o "$APP/Contents/Library/LaunchServices/$HELPER_NAME"

chmod +x "$APP/Contents/Library/LaunchServices/$HELPER_NAME"

cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Embed Sparkle (preserve symlinks). Hardened Runtime stays off (see sign_app.sh).
mkdir -p "$APP/Contents/Frameworks"
rm -rf "$APP/Contents/Frameworks/Sparkle.framework"
cp -a "$SPARKLE_ROOT/Sparkle.framework" "$APP/Contents/Frameworks/"

# Ad-hoc by default; CI sets CODESIGN_IDENTITY for the fixed certificate.
"$ROOT/scripts/sign_app.sh" "$APP"

echo "Built: $APP"
file "$APP/Contents/MacOS/$APP_NAME"
file "$APP/Contents/Library/LaunchServices/$HELPER_NAME"
du -sh "$APP"
