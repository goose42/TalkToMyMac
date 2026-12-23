# #0032 — Point to the right permission on macOS 27.3

- Branch: `jv.permission-help-27-3` · Merged: 2026-12-22 · Commits: 49e6280

## Why
After installing 1.1.0 on a second Mac, the user saw "Accessibility access required" but couldn't find how to
turn it on. macOS 27.3 split Accessibility in two, and the setting that kept the name lists only assistive apps.
Macs that granted access before upgrading keep it, so the problem only shows on new installs.

## What changed
- On 27.3 and later, the paste alert, Settings → General and the shortcut errors name System & App Protection
  Override. Earlier versions still say Accessibility.
- The 27.3 steps say how to add the app if it isn't listed.
- The README has an "If text doesn't paste" section.

## Files touched
- Core: `ControlPermission.swift`
- App: `AppDelegate.swift`, `PasteDelivery.swift`, `SettingsWindowController.swift`, `ShortcutManager.swift`
- Tests: `ControlPermissionTests.swift`
- Docs: `README.md`

## Decisions & trade-offs
- Names come from System Settings' own strings on 27.3.1.
- The `Privacy_Accessibility` link is unchanged. System Settings has a separate `Privacy_AccessibilityApps` link,
  which appears to be the assistive-only list.
- The steps recommend full access. Whether `AXIsProcessTrusted` is true with only specific apps allowed is unknown.

## Tests
Unit tests cover the version cutoff, names and steps. Unit and script suites pass, and `make build` succeeds.

## Follow-ups / known gaps
- Granting the permission on a fresh 27.3 install, and the new text on screen, haven't been checked.
- Reaches installed copies only with the next release.
