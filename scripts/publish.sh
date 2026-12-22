#!/bin/bash
# Publishes what scripts/release.sh built, as a GitHub release. Everyone with the app gets it.
#   make publish VERSION=1.2.3
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/release-common.sh

VERSION="${1:-}"
require_version "$VERSION"
TAG="v$VERSION"
FILES=("$OUT/TalkToMyMac.zip" "$OUT/appcast.xml" "$OUT/install.sh")
BUILT_VERSION="" BUILT_COMMIT=""
if [ -f "$OUT/BUILT_FROM" ]; then read -r BUILT_VERSION BUILT_COMMIT < "$OUT/BUILT_FROM"; fi
[ "$BUILT_VERSION" = "$VERSION" ] || fail "$VERSION hasn't been built. Run: make release VERSION=$VERSION"
for file in "${FILES[@]}"; do [ -f "$file" ] || fail "$file is missing. Run: make release VERSION=$VERSION"; done
HEAD="$(git rev-parse HEAD)"
[ "$BUILT_COMMIT" = "$HEAD" ] || fail "The build is from a different commit. Run: make release VERSION=$VERSION"
require_clean_tree
git fetch -q origin main
[ "$HEAD" = "$(git rev-parse FETCH_HEAD)" ] || fail "Releases are made from origin/main. Merge first, then build again."

echo "About to publish TalkToMyMac $VERSION to github.com/$REPO:"
echo "  commit  $(git log -1 --format='%h %s')"
for file in "${FILES[@]}"; do echo "  file    $(basename "$file") ($(du -h "$file" | cut -f1 | tr -d ' '))"; done
printf 'Everyone with the app will be offered this update. Type %s to publish: ' "$VERSION"
read -r answer || true
[ "${answer:-}" = "$VERSION" ] || fail "Nothing was published."

# A tag left by an earlier attempt is fine if it's this commit.
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || git tag -a "$TAG" -m "TalkToMyMac $VERSION"
[ "$(git rev-parse "$TAG^{commit}")" = "$HEAD" ] || fail "$TAG already exists on another commit."
git push origin "refs/tags/$TAG"
# A draft until every file is uploaded, so nobody is offered half a release.
gh release create "$TAG" "${FILES[@]}" --repo "$REPO" --draft --verify-tag \
    --title "TalkToMyMac $VERSION" --generate-notes \
    || fail "The upload failed. Nobody was offered the update. Delete the draft at github.com/$REPO/releases, then try again."
gh release edit "$TAG" --repo "$REPO" --draft=false --latest
echo "✅ Published https://github.com/$REPO/releases/tag/$TAG"
