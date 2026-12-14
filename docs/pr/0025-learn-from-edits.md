# #0025 — Suggest dictionary words from edits made after a paste

- Branch: `jv.learn-from-edits` · Merged: not yet · Commits: 4bd06bc

## Why
The user fixes mis-heard words by hand right after dictating, and asked for those fixes to reach the
dictionary. This came out of a wider idea, using the words on screen to settle low-confidence words,
which is deferred (see Follow-ups).

## What changed
- After a paste, the app follows that text box for twice the recording's length, at least 30 seconds.
  It stops when the box is cleared (sent), focus moves, or another app comes forward.
- When one to three words are swapped for something that sounds alike, the floating indicator asks
  "Always replace “hotel” with “OTel”?". Add to Dictionary saves the pair; Ignore never asks about it
  again; unanswered, it goes away after 20 seconds.
- Settings → General → "Suggest dictionary words from my edits", on by default.

## Files touched
- Core: `PasteCorrection` (new, with `CorrectionTracker`), `DictionaryEditor.learn`.
- App: `PasteEditWatcher` (new), `FloatingIndicator`, `AppDelegate`, `FormattingSettings`,
  `SettingsWindowController`.
- Tests: `PasteCorrectionTests` (new), `DictionaryEditorTests`.

## Decisions & trade-offs
- **Ask, don't add silently.** A dictionary entry applies everywhere, so "hotel" → "OTel" changes every
  "hotel". The popup warns when the replaced words are ordinary ones.
- **No check against the recording.** Only FluidAudio's Parakeet gives word confidence and timing here;
  the MLX models (the user was on Cohere) return only text. Similar spelling plus the user's approval
  works with every engine.
- **The heard form comes from the raw transcript,** since formatting may have changed the word and the
  dictionary matches what the engine wrote.
- **Polling every 0.4 s, not `AXObserver`.** Mail's message body is a web area whose own value is empty,
  so its child text has to be re-read anyway. Reads run off the main thread.
- **Electron apps** build their accessibility tree only after `AXManualAccessibility` is set, and Claude
  took 1.5–2.5 s. It's set when recording starts and left on until the app quits.
  `AXEnhancedUserInterface` is avoided: it's reported to break window managers.
- **Spell checking is pinned to the user's main language, on the lowercased word.** By default macOS
  tries every language ("otel" is Turkish for hotel) and accepts most capitalized words.

## Tests
- `swift test`: 548 pass.
- By hand: the real watcher against a TextEdit document (suggested, withdrawn when undone, suggested when
  cleared). The popup was rendered offscreen.
- A prototype read text boxes in Messages, Mail, Slack and Claude, and recognised corrections in Messages
  and Mail.

## Follow-ups / known gaps
- Not recorded as tested: a real dictation with the finished feature, or clicking the popup's buttons.
- Chrome and Zed don't expose their text boxes. Known terminals are skipped (`TerminalApps`).
- A fix made within about 2 seconds of starting the next dictation is lost.
- **On-screen words (deferred).** On 24 synthetic clips with 100 candidate terms, FluidAudio's
  `VocabularyBoostingSession` approach added about 0.12 s but made 22 wrong swaps to 12 right ones with
  spotter rescue off. Also requiring Parakeet confidence under 0.8 or an exact spelling match left 12
  right and 0 wrong. The rule was chosen on those same clips, so it needs testing on real speech.
