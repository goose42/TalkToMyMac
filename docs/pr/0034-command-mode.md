# #0034 — add voice command mode for TinyFish web search and sourced answers

- Branch `jv.command-mode` · Merge pending · Implementation `d50d713`

## Why

Users want to ask a spoken question and read a sourced answer while keeping their current app in focus.

## What changed

Hold Fn + Control and release either key to search. The panel shows progress, the answer, links and Copy.
Escape cancels or dismisses it. Settings → Commands manages the shortcut, TinyFish key, model and prompt.

## Files touched

- Core includes CommandChord, RecorderController, TinyFishSearchProvider and WebSearchCommand.
- App changes cover shortcut handling, AppDelegate, CommandSettingsView and CommandPanel.
- CommandTests, LiveCommandTests and the web-search evaluation suite cover the new path.

## Decisions & trade-offs

Fn alone already starts dictation. Adding Control reuses the recording and routes it away from paste,
archiving and history. TinyFish receives the question and can fetch extra page text for sparse snippets.
Apple Intelligence summarizes locally by default. Selecting a remote provider also shares the question
and evidence with that provider. A generation failure leaves sources available.

## Tests

The project tests, evaluation harness, signed build and opt-in live TinyFish search with Apple Intelligence
passed. Seven fixed evidence cases passed twice each with the local judge.

## Follow-ups / known gaps

Verify the physical shortcut, microphone, panel focus and Copy on a Mac. Live Groq and OpenRouter
calls remain unverified. Citation checks validate source numbers only.
