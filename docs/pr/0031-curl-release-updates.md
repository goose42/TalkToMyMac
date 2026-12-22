# #0031 — Install with curl and update from GitHub Releases

- Branch: `jv.curl-release-updates` · Merged: 2026-12-22 · Commits: a44f6a0, 3ce22be, 28a6915, d11471d

## Why
Installing meant cloning the repo and building with Xcode. The user wanted a `curl` install, builds made on
their own Mac rather than GitHub Actions, no Apple developer account, and updates driven by version tags.

## What changed
- `curl … install.sh | bash` installs the latest GitHub release.
- Release builds check for updates daily and have "Check for Updates…" in the menu and a Software Update
  section in Settings → General. Nothing installs until the user agrees.
- `make release VERSION=x.y.z` builds a release locally; `make publish` tags and uploads it after asking.
- Source builds show their version but never update themselves.

## Files touched
- Core: `UpdateConfiguration`, `UpdateRelaunchGate`.
- App: `AppUpdater` (wraps Sparkle), `AppDelegate`, `SettingsWindowController`.
- Build: `Makefile`, `Package.swift` (Sparkle 2.11), `scripts/{install,release,publish,release-common,sign-app}.sh`.
- Docs: `docs/releasing.md`, `README.md`, `CLAUDE.md`.

## Decisions & trade-offs
- **Sparkle, not a hand-written updater,** since the app can type into other apps. It accepts an update if
  either its EdDSA key or the code-signing certificate matches, so a self-signed app works.
- **Self-signed, not notarized.** `curl` doesn't quarantine downloads, so Gatekeeper doesn't block them. Browser
  downloads are blocked.
- **The certificate must not change.** macOS ties permissions to it, and `install.sh` pins it.
- **Update settings exist only in release builds.** Source builds may be signed with another certificate, so
  replacing one would lose its permissions.
- **`RecorderController.state` isn't enough to know the app is free:** it's `.idle` while text is still being
  transcribed. `UpdateRelaunchGate` counts unfinished dictations too.
- **`generate_appcast` only warns when it can't sign,** so `release.sh` checks the feed for a signature.
- **Releases are stripped.** Debug symbols and C++ `__FILE__` strings contained paths from the build Mac.
- Releases are drafts until every file is uploaded, because the app and installer read `releases/latest`.

## Tests
- New: `UpdateConfigurationTests`, `UpdateRelaunchGateTests`, `scripts/test-install.sh`, `scripts/test-release.sh`.
- By hand, on macOS 27.0.1: a 9.0.1 → 9.0.2 update from localhost using a small Sparkle driver; tampered and
  wrongly signed updates rejected; 1.1.0 installed over 1.0.0 with `install.sh`, with Microphone and
  Accessibility access kept; the MLX helper transcribed a sentence.

## Follow-ups / known gaps
- **Not tested on macOS 27.3,** which split the Accessibility permission. Developers report its prompt may not
  appear for new apps, so the in-app permission instructions may need changing.
- Not tested: updating from inside the running app, an update accepted mid-dictation, and saved API keys after
  an update.
- The README's install command returns 404 until v1.1.0 is published.
- `install.sh` stops a running copy with a signal, so sound muted for a recording in progress stays muted.
