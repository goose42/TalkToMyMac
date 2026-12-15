# #0028 — Start and stop dictation with a mouse button

- Branch: `jv.mouse-toggle-button` · Merged: 2026-12-15 · Commits: `647b6c6`

## Why
The user wanted a second trigger for the start/stop toggle: a button on their Bluetooth mouse.

## What changed
- Settings → General → Shortcuts has a "Start / stop (mouse button)" field. Click it and press a middle or
  side button with the pointer over the window. Esc cancels, ✕ removes the button. Off by default.
- The button does what the toggle shortcut does, including latching a push-to-talk recording.
- While set, the button no longer does its usual job (such as Back) in other apps.

## Files touched
- Core: `MouseButtonShortcut` (new; also holds `MouseButtonPress`, which decides what to consume).
- App: `MouseButtonMonitor` and `MouseButtonRecorderView` (new), `ShortcutManager`, `SettingsWindowController`.
- Tests: `MouseButtonShortcutTests` (new).
- Docs: `README.md`.

## Decisions & trade-offs
- **A separate type and UserDefaults key** (`toggleMouseButton`, the button number), so saved
  `GlobalShortcut`s still decode and the keyboard shortcut keeps working alongside.
- **It sends `.togglePressed`,** so `RecorderController` needed no changes.
- **An active event tap,** because a listen-only one couldn't stop the button from also going Back. It needs
  Accessibility, like Fn shortcuts. Press, drag and release are consumed together, so no app sees half a click.
- **Its own monitor,** not part of `FunctionKeyMonitor`, whose tap runs only while a shortcut uses Fn.
- **Left and right are rejected,** since binding one would take normal clicking away.
- Button numbers are zero-based in the system but shown from one, so the first side button is "Mouse Button 4".

## Tests
- `make test`: 604 pass in the main suite, 10 of them new. `make build` succeeds.
- The user tried the build and confirmed that it works.

## Follow-ups / known gaps
- The setting is a button number, not a device: the same button on any connected mouse triggers it.
- Some mice send a keystroke from their side buttons. The field says so if it sees a key; that keystroke can
  only be used by recording it as the toggle shortcut, replacing the current one.
- No modifier + click combinations, and no mouse button for push to talk.
