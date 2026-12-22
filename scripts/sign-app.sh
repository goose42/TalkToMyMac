#!/bin/bash
# Signs an app bundle from the inside out, as code signing requires. Used by `make build`.
#   scripts/sign-app.sh <app> <identity, or - for ad-hoc> <bundle identifier>
set -euo pipefail

APP="$1" IDENTITY="$2" IDENTIFIER="$3"
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
HELPERS="$APP/Contents/Helpers"

sign() { codesign --force --sign "$IDENTITY" "$@" 2>&1 | { grep -v ': replacing existing signature$' || true; }; }

# Sparkle's parts keep their own identifiers and entitlements.
for part in XPCServices/Downloader.xpc XPCServices/Installer.xpc Autoupdate Updater.app; do
    sign --preserve-metadata=identifier,entitlements "$SPARKLE/Versions/B/$part"
done
sign "$SPARKLE"

if [ -d "$HELPERS/ttm-transcriber-mlx.app" ]; then
    sign --identifier "$IDENTIFIER.transcriber-mlx" "$HELPERS/ttm-transcriber-mlx.app"
fi
sign --identifier "$IDENTIFIER.transcriber" "$HELPERS/ttm-transcriber"
sign --identifier "$IDENTIFIER" "$APP"
