#!/bin/bash
# Installs or updates TalkToMyMac from its latest GitHub release:
#
#   curl -fsSL https://github.com/goose42/TalkToMyMac/releases/latest/download/install.sh | bash
#
# Set TTM_INSTALL_DIR to install somewhere other than /Applications.
#
# Everything is in functions and only the last line runs anything, so a download that's cut off
# partway does nothing.

fail() { echo "❌ $*" >&2; exit 1; }

cleanup() {
    [ -n "${work:-}" ] && rm -rf "$work"
    [ -n "${staged:-}" ] && rm -rf "$staged"
    return 0
}

main() {
    set -euo pipefail
    local url="${TTM_DOWNLOAD_URL:-https://github.com/goose42/TalkToMyMac/releases/latest/download}"
    # The certificate every release is signed with. Your Mac doesn't need to trust it; it only has to match.
    local certificate=C2CBE116942D66E0476C79E61C71268E632649BC
    local requirement="identifier \"com.talktomymac.dictate\" and certificate leaf = H\"$certificate\""

    [ "$(uname -s)" = Darwin ] || fail "TalkToMyMac only runs on a Mac."
    # Not `uname -m`, which says x86_64 in a terminal running under Rosetta.
    [ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" = 1 ] || fail "TalkToMyMac needs a Mac with Apple silicon."
    [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ] || fail "TalkToMyMac needs macOS 26 or later."

    local folder="${TTM_INSTALL_DIR:-/Applications}"
    if [ -z "${TTM_INSTALL_DIR:-}" ] && [ ! -w "$folder" ]; then folder="$HOME/Applications"; fi
    mkdir -p "$folder"
    local app="$folder/TalkToMyMac.app"

    # Not local, so `cleanup` still sees them when the script exits.
    work="$(mktemp -d)"
    staged="$folder/.TalkToMyMac.installing.$$"
    trap cleanup EXIT

    echo "Downloading TalkToMyMac…"
    curl -fL --progress-bar "$url/TalkToMyMac.zip" -o "$work/app.zip" || fail "The download failed. Nothing was changed."
    ditto -x -k "$work/app.zip" "$work/app" 2>/dev/null || fail "The download is damaged. Nothing was changed."
    codesign --verify --deep --strict -R="$requirement" "$work/app/TalkToMyMac.app" 2>/dev/null \
        || fail "The download isn't signed by TalkToMyMac's developer. Nothing was changed."

    local resets_permissions=""
    if [ -d "$app" ] && ! codesign --verify -R="$requirement" "$app" 2>/dev/null; then resets_permissions=1; fi

    # Copy next to the old app first, so that swapping them is two quick renames.
    ditto "$work/app/TalkToMyMac.app" "$staged" || fail "Couldn't write to $folder. Nothing was changed."

    # Only the copy being replaced.
    if pkill -f "^$app/Contents/MacOS/TalkToMyMac" 2>/dev/null; then sleep 1; fi
    if [ -e "$app" ]; then
        mv "$app" "$work/old.app" || fail "Couldn't replace $app. If macOS asked to let your terminal manage \
apps, allow it in System Settings > Privacy & Security > App Management, then try again."
    fi
    if ! mv "$staged" "$app"; then
        [ -e "$work/old.app" ] && mv "$work/old.app" "$app"
        fail "Couldn't install to $folder. The previous version is still there."
    fi

    echo "✅ Installed TalkToMyMac $(defaults read "$app/Contents/Info" CFBundleShortVersionString) in $folder"
    if [ -n "$resets_permissions" ]; then
        echo "   The copy it replaced was signed differently, so macOS will ask for its permissions again. If they"
        echo "   look on but don't work, remove TalkToMyMac from each list in Privacy & Security and add it back."
    fi
    if [ -z "${TTM_NO_LAUNCH:-}" ]; then open "$app"; fi
}

main "$@"
