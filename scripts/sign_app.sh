#!/bin/bash
# Code-sign dist/DisplayKeep.app, inside out.
#
#   CODESIGN_IDENTITY  SHA-1 hash (or name) of the signing identity. Unset = ad-hoc.
#
# With an identity the app gets a *stable designated requirement*
#   identifier "com.displaykeep.app" and certificate leaf = H"<sha1>"
# so Gatekeeper and the login-item registration stay consistent across updates.
# Hardened Runtime is intentionally NOT enabled: library validation needs a
# Team ID, which a self-signed certificate does not have, and would stop Sparkle
# from loading.
set -euo pipefail

APP="${1:?usage: sign_app.sh path/to/DisplayKeep.app}"
BUNDLE_ID="com.displaykeep.app"
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
IDENT="${CODESIGN_IDENTITY:--}"

xattr -cr "$APP" 2>/dev/null || true

sign() { codesign --force --sign "$IDENT" --timestamp=none "$@"; }

# Privileged helper embedded for optional「合盖保持唤醒」.
HELPER="$APP/Contents/Library/LaunchServices/com.displaykeep.app.helper"
if [ -f "$HELPER" ]; then
    sign "$HELPER"
fi

# Sparkle's nested code first (XPC services, Autoupdate, Updater.app), then the framework.
if [ -d "$SPARKLE" ]; then
    B="$SPARKLE/Versions/B"
    for xpc in "$B"/XPCServices/*.xpc; do
        [ -e "$xpc" ] && sign --preserve-metadata=entitlements "$xpc"
    done
    [ -e "$B/Autoupdate" ] && sign "$B/Autoupdate"
    [ -e "$B/Updater.app" ] && sign "$B/Updater.app"
    sign "$SPARKLE"
fi

if [ "$IDENT" = "-" ]; then
    sign "$APP"
else
    sign -r="designated => identifier \"$BUNDLE_ID\" and certificate leaf = H\"$(printf '%s' "$IDENT" | tr 'A-F' 'a-f')\"" "$APP"
fi
codesign --verify --deep --strict "$APP"
echo "Signed $APP with identity: ${IDENT}"
codesign -d -r- "$APP" 2>&1 | sed -n 's/^designated => /designated requirement: /p'
