# #0026 — Fit dictations into the sentence around the cursor

- Branch: `jv.mid-sentence-dictation` · Merged: 2026-12-14 · Commits: c981c2d

## Why
Speech models return every dictation as a full sentence. Dictated into the middle of an existing one, the
capital and period are wrong and had to be fixed by hand. PR #25 had made reading the text box possible.

## What changed
- Just before pasting, the app reads up to 200 characters on each side of the cursor (or selection).
- After unfinished text, the dictation loses its leading capital. It also loses its final period if
  something follows on the same line; at the end of an unfinished sentence the period stays.
- Missing spaces are added on either side, also between finished sentences.
- Settings → General → Delivery → "Match the sentence around the cursor", on by default.
- History stores the fitted text without its outer spaces.

## Files touched
- Core: `SentenceFit` and `CursorContext` (new), `RecorderController`, `Protocols` (`CursorFitting`),
  `ShortDictation` (helpers shared with `SentenceFit`).
- App: `CursorFitter` (new), `TextBoxReader` and `SpellCheck` (moved out of `PasteEditWatcher`),
  `AppDelegate`, `FormattingSettings`, `SettingsWindowController`, `TranscriptionStore`.
- Tests: `SentenceFitTests`, `CursorContextTests` (new), `RecorderControllerTests`.

## Decisions & trade-offs
- **Read at paste time, not when recording starts,** so moving the cursor while speaking works. The paste
  waits at most 0.3 s; past that, or if anything can't be read, the text goes out unchanged.
- **Fitting runs after formatting and its output is `finalText`.** The replacement review and the edit
  watcher both require the last paste to equal `finalText`.
- **Names need two checks.** The spell checker rejects "monday" but accepts "sam", so `NLTagger` is used too.
  It judges the word in a fixed sentence ("I met … yesterday."): in the user's own sentence it took "Quick"
  for a name. In a sample of 237 ordinary words, only "house" was mistaken for one.
- **Lowercasing is English only,** since German capitalizes nouns. The surrounding text is included in
  language detection, which is unreliable on short phrases.
- **Left alone:** dictations with line breaks, terminals (their text is the whole scrollback) and passwords.
- WebKit editors such as Mail's body give the cursor as text markers, so they have a separate path.

## Tests
- `make test`: 574 pass. `make build` succeeds.
- The real spell checker and name tagger were tried on sample words.

## Follow-ups / known gaps
- Reading the cursor is not recorded as tested in any real app. Mail's text-marker path is the least certain.
- Chrome and Zed didn't expose their text boxes in PR #25, so no change is expected there.
- Names that are also words ("Will", "Mark"), and a few others ("Nick", "Dan"), are lowercased unless they're
  in the dictionary.
