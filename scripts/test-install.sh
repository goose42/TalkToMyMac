#!/bin/bash
# Tests scripts/install.sh against a server on this Mac and a temporary folder. It never touches
# /Applications or a running copy of the app. Needs the identity from `make setup-signing`.
set -uo pipefail
cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
SERVER=""
trap '[ -n "$SERVER" ] && kill "$SERVER" 2>/dev/null; rm -rf "$WORK"' EXIT
FAILURES=0
pass() { echo "✅ $1"; }
fail() { echo "❌ $1"; sed 's/^/     /' "$WORK/log"; FAILURES=$((FAILURES + 1)); }
expect() { local name="$1"; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }

IDENTITY="$(security find-identity -v -p codesigning | awk '/TalkToMyMac Dev/ {print $2; exit}')"
[ -n "$IDENTITY" ] || { echo "Run 'make setup-signing' first."; exit 1; }
[ -f scripts/install.sh ] || { echo "❌ scripts/install.sh is missing"; exit 1; }

# The installer, trusting this Mac's certificate instead of the one releases are signed with.
sed -E "s/^( *)local certificate=.*/\1local certificate=$IDENTITY/" scripts/install.sh > "$WORK/install.sh"
grep -q "certificate=$IDENTITY" "$WORK/install.sh" || { echo "❌ couldn't set the test certificate"; exit 1; }

echo 'int main(void) { return 0; }' > "$WORK/main.c"
clang "$WORK/main.c" -o "$WORK/main"

# make_zip <version> <identity>: publishes a tiny stand-in app on the test server.
make_zip() {
    local app="$WORK/src/TalkToMyMac.app"
    rm -rf "$WORK/src" && mkdir -p "$app/Contents/MacOS" "$WORK/www"
    cp Info.plist "$app/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $1" "$app/Contents/Info.plist"
    cp "$WORK/main" "$app/Contents/MacOS/TalkToMyMac"
    codesign --force --sign "$2" --identifier com.talktomymac.dictate "$app" 2>/dev/null
    rm -f "$WORK/www/TalkToMyMac.zip"
    ditto -c -k --keepParent "$app" "$WORK/www/TalkToMyMac.zip"
}
run() { # run [script]: as users do, piped into bash
    TTM_DOWNLOAD_URL="$URL" TTM_INSTALL_DIR="$WORK/Apps" TTM_NO_LAUNCH=1 bash < "${1:-$WORK/install.sh}" > "$WORK/log" 2>&1
}
version() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$WORK/Apps/TalkToMyMac.app/Contents/Info.plist" 2>/dev/null; }
is_version() { [ "$(version)" = "$1" ]; }
only_the_app() { [ "$(ls -A "$WORK/Apps")" = "TalkToMyMac.app" ]; }
fails() { ! run "$@"; }

mkdir -p "$WORK/www" "$WORK/Apps"
PORT=$((20000 + RANDOM % 20000))
/usr/bin/python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$WORK/www" >/dev/null 2>&1 &
SERVER=$!
URL="http://127.0.0.1:$PORT"
for _ in $(seq 50); do curl -fs "$URL/" >/dev/null && break; sleep 0.1; done

make_zip 1.0.1 "$IDENTITY"
expect "installs from scratch" run
expect "  the right version" is_version 1.0.1
expect "  leaving nothing else behind" only_the_app

touch "$WORK/Apps/TalkToMyMac.app/Contents/stale"
make_zip 1.0.2 "$IDENTITY"
expect "replaces an older copy" run
expect "  with the new version" is_version 1.0.2
expect "  as a whole, not merged into it" test ! -e "$WORK/Apps/TalkToMyMac.app/Contents/stale"
expect "  leaving nothing else behind" only_the_app

make_zip 1.0.3 -
expect "refuses an app signed by someone else" fails
expect "  keeping the installed copy" is_version 1.0.2
expect "  leaving nothing else behind" only_the_app

make_zip 1.0.3 "$IDENTITY"
rm -rf "$WORK/t" && ditto -x -k "$WORK/www/TalkToMyMac.zip" "$WORK/t"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString 6.6.6" "$WORK/t/TalkToMyMac.app/Contents/Info.plist"
rm "$WORK/www/TalkToMyMac.zip" && ditto -c -k --keepParent "$WORK/t/TalkToMyMac.app" "$WORK/www/TalkToMyMac.zip"
expect "refuses an app changed after signing" fails
expect "  keeping the installed copy" is_version 1.0.2

echo "not a zip" > "$WORK/www/TalkToMyMac.zip"
expect "refuses a damaged download" fails
expect "  keeping the installed copy" is_version 1.0.2

rm "$WORK/www/TalkToMyMac.zip"
expect "stops when the download fails" fails
expect "  keeping the installed copy" is_version 1.0.2

# A connection dropped partway through the script itself.
make_zip 1.0.4 "$IDENTITY"
SIZE=$(wc -c < "$WORK/install.sh")
for percent in 25 50 75 95; do
    head -c $((SIZE * percent / 100)) "$WORK/install.sh" > "$WORK/cut.sh"
    run "$WORK/cut.sh"
    expect "does nothing when cut off at $percent%" is_version 1.0.2
done

[ "$FAILURES" -eq 0 ] || { echo "$FAILURES failed"; exit 1; }
