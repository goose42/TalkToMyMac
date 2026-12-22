#!/bin/bash
# Builds a release into build/release, ready for scripts/publish.sh. Uploads nothing.
#   make release VERSION=1.2.3
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/release-common.sh

VERSION="${1:-}"
require_version "$VERSION"
LATEST="$(latest_version)"
[ -z "$LATEST" ] || is_newer "$VERSION" "$LATEST" || fail "The version must be newer than $LATEST, the latest tag."
require_clean_tree
COMMIT="$(git rev-parse HEAD)"

# The certificate install.sh checks for. Any other would cost users their permissions.
CERTIFICATE="$(sed -nE 's/^ *local certificate=([0-9A-F]{40})$/\1/p' scripts/install.sh)"
security find-identity -v -p codesigning | grep -q "$CERTIFICATE" \
    || fail "The certificate releases are signed with isn't on this Mac. See docs/releasing.md to restore it."
xcrun metal --version >/dev/null 2>&1 \
    || fail "Xcode's Metal toolchain is missing. Install it with: xcodebuild -downloadComponent MetalToolchain"

echo "==> Testing"
swift test --parallel
make --no-print-directory test-scripts

echo "==> Building the MLX helper"
make --no-print-directory transcriber-mlx

echo "==> Building TalkToMyMac $VERSION"
rm -rf "$OUT" && mkdir -p "$OUT/feed"
PLIST="$OUT/Info.plist" APP="$OUT/TalkToMyMac.app"
cp Info.plist "$PLIST"
/usr/libexec/PlistBuddy \
    -c "Set :CFBundleVersion $VERSION" \
    -c "Set :CFBundleShortVersionString $VERSION" \
    -c "Add :SUFeedURL string https://github.com/$REPO/releases/latest/download/appcast.xml" \
    -c "Add :SUPublicEDKey string $SPARKLE_PUBLIC_KEY" \
    -c "Add :SUEnableAutomaticChecks bool true" \
    -c "Add :SUScheduledCheckInterval integer 86400" \
    -c "Add :SUAllowsAutomaticUpdates bool false" \
    "$PLIST"
make --no-print-directory build APP_BUNDLE="$APP" INFO_PLIST="$PLIST" SIGN_ID="$CERTIFICATE" STRIP=1

echo "==> Checking"
codesign --verify --deep --strict \
    -R="identifier \"com.talktomymac.dictate\" and certificate leaf = H\"$CERTIFICATE\"" "$APP"
[ -d "$APP/Contents/Helpers/ttm-transcriber-mlx.app" ] || fail "The MLX helper is missing from the app."
if grep -rlF "$HOME/" "$APP"; then fail "The files above contain paths from this Mac."; fi

ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/feed/TalkToMyMac.zip"
.build/artifacts/sparkle/Sparkle/bin/generate_appcast --account "$SPARKLE_ACCOUNT" \
    --download-url-prefix "https://github.com/$REPO/releases/download/v$VERSION/" \
    --link "https://github.com/$REPO" -o "$OUT/appcast.xml" "$OUT/feed"
# generate_appcast only warns when it can't sign.
grep -q 'sparkle:edSignature="' "$OUT/appcast.xml" || fail "The update feed isn't signed."
grep -qF "releases/download/v$VERSION/TalkToMyMac.zip" "$OUT/appcast.xml" || fail "The update feed has the wrong download link."
mv "$OUT/feed/TalkToMyMac.zip" "$OUT/TalkToMyMac.zip"
rm -rf "$OUT/feed"
cp scripts/install.sh "$OUT/install.sh"

require_clean_tree
[ "$(git rev-parse HEAD)" = "$COMMIT" ] || fail "The commit changed during the build."
echo "$VERSION $COMMIT" > "$OUT/BUILT_FROM"
echo "✅ Built $VERSION in $OUT ($(du -h "$OUT/TalkToMyMac.zip" | cut -f1 | tr -d ' ')). To release it: make publish VERSION=$VERSION"
