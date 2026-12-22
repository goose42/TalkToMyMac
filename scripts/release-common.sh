# Shared by release.sh and publish.sh.
REPO="goose42/TalkToMyMac"
OUT="build/release"
# Signs update downloads, on top of the app's own code signature. The private half is in the login
# keychain of the Mac that makes releases; see docs/releasing.md.
SPARKLE_ACCOUNT="talktomymac"
SPARKLE_PUBLIC_KEY="dzXlfiAK+4A8Dp5Wo6Wk+kWfDArMUoAiPnF7NVYOLsI="

fail() { echo "❌ $*" >&2; exit 1; }

require_version() {
    [[ "$1" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] \
        || fail "The version must look like 1.2.3, e.g. make release VERSION=1.2.3"
}

# The highest released version, from the v* tags.
latest_version() { git tag --list 'v[0-9]*' --sort=-version:refname | head -1 | sed 's/^v//'; }

is_newer() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1)" = "$1" ]; }

require_clean_tree() {
    [ -z "$(git status --porcelain)" ] || fail "There are uncommitted changes. Commit or stash them first."
}
