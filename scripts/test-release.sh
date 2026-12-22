#!/bin/bash
# Tests the checks scripts/release.sh and scripts/publish.sh make before doing anything, in a
# throwaway repo. Nothing is built, tagged or uploaded.
set -uo pipefail
cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAILURES=0
# refuses <name> <expected message> <command…>
refuses() {
    local name="$1" message="$2"; shift 2
    if (cd "$WORK/repo" && "$@") > "$WORK/log" 2>&1 < /dev/null; then
        echo "❌ $name: it went ahead"; FAILURES=$((FAILURES + 1))
    elif grep -qF "$message" "$WORK/log"; then
        echo "✅ $name"
    else
        echo "❌ $name: expected \"$message\", got:"; sed 's/^/     /' "$WORK/log"; FAILURES=$((FAILURES + 1))
    fi
}

mkdir -p "$WORK/repo" && cp -R scripts Info.plist "$WORK/repo/"
git init -q --bare "$WORK/origin.git"
(
    cd "$WORK/repo" && git init -q -b main && git config user.name Test && git config user.email test@example.com
    printf 'build/\n' > .gitignore
    git add -A && git commit -qm one && git tag v1.0 && git tag v1.9.0 && git tag v1.10.0
    git remote add origin "$WORK/origin.git" && git push -q origin main
)
RELEASE="bash scripts/release.sh" PUBLISH="bash scripts/publish.sh"

refuses "release needs a version"            "must look like 1.2.3" $RELEASE
refuses "release rejects two-part versions"  "must look like 1.2.3" $RELEASE 1.11
refuses "release rejects a leading v"        "must look like 1.2.3" $RELEASE v1.11.0
refuses "release rejects leading zeros"      "must look like 1.2.3" $RELEASE 1.011.0
refuses "release rejects an existing version" "newer than 1.10.0"   $RELEASE 1.10.0
refuses "versions compare as numbers"        "newer than 1.10.0"    $RELEASE 1.9.9
touch "$WORK/repo/stray"
refuses "release needs a clean tree"         "uncommitted changes"  $RELEASE 1.11.0
rm "$WORK/repo/stray"

refuses "publish needs a version"            "must look like 1.2.3" $PUBLISH
refuses "publish needs a build"              "make release VERSION=1.11.0" $PUBLISH 1.11.0
OUT="$WORK/repo/build/release" && mkdir -p "$OUT"
touch "$OUT/TalkToMyMac.zip" "$OUT/appcast.xml" "$OUT/install.sh"
echo "1.11.0 0000000000000000000000000000000000000000" > "$OUT/BUILT_FROM"
refuses "publish needs a build of this commit" "different commit"   $PUBLISH 1.11.0
echo "1.11.0 $(git -C "$WORK/repo" rev-parse HEAD)" > "$OUT/BUILT_FROM"
refuses "publish needs the version that was built" "make release VERSION=1.12.0" $PUBLISH 1.12.0
refuses "publish needs a yes"                "Nothing was published" $PUBLISH 1.11.0
(cd "$WORK/repo" && git commit -q --allow-empty -m two)
echo "1.11.0 $(git -C "$WORK/repo" rev-parse HEAD)" > "$OUT/BUILT_FROM"
refuses "publish needs a merged commit"      "origin/main"          $PUBLISH 1.11.0

if [ -n "$(git -C "$WORK/origin.git" tag)" ]; then echo "❌ a tag was pushed"; FAILURES=$((FAILURES + 1)); fi
[ "$FAILURES" -eq 0 ] || { echo "$FAILURES failed"; exit 1; }
