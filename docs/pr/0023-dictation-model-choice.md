# #0023 — Let any downloaded model be used for dictation

- Branch: `jv.dictation-model-choice` · Merged: not yet · Commits: 3301f81

## Why
After comparing models (#0021, #0022), the user found no way to dictate with the winner, or to delete a
downloaded model. #0021 had deliberately kept models comparison-only; this reverses that.

## What changed
- Settings → Models offers every model for dictation, with download, cancel, status and warnings (over
  half of memory, no punctuation). English-only models have no language choice.
- A Downloaded Models section lists each model's size with a Delete button. Deleting the model in use
  switches dictation to Apple's. The Compare Models window and Storage delete the same way.
- The Load/Unload buttons are gone: choosing a model loads it, turning external models off frees it.
- A model that finishes downloading loads by itself if it's the chosen one.

## Files touched
- Core: `TranscriptionEngine` (a case per `ComparisonModel`, language rule, deadline, invented speech).
- App: `HelperTranscriptionService` and `DictationModels` (new), `TranscriptionRouter`, `ModelsView`,
  `StorageView`, `ModelComparisonView`, `ComparisonModelLibrary`, `ParakeetTranscriptionService`.

## Decisions & trade-offs
- **Everything but Apple's and Parakeet v3 runs in a helper process.** MLX can't be built into the app
  by `swift build`. v3 stays in the app so the existing dictation path doesn't change.
- **Apple's model takes over** while a model loads, or if the helper crashes or passes its deadline
  (10 s plus half the recording's length). The helper is then restarted for the next dictation.
- **Invented speech:** given silence, Cohere wrote "Thank you." and Whisper "you". Results of five words
  or fewer from MLX models are checked with Apple's model and dropped if it hears nothing. Costs about
  50 ms on short dictations. Speech only the MLX model could hear is lost.
- **Cohere with Automatic uses the Mac's language,** since it can't detect one. It treats languages it
  doesn't support as English.
- **`ComparisonModelLibrary` now downloads and deletes every model,** v3 included, so the views agree.
- The setting is still saved as `parakeetLanguage`, so existing choices carry over.

## Tests
- `TranscriptionEngineTests`, `ComparisonModelTests`: engine/model mapping, language rule, deadline,
  invented speech. `swift test`: 525 pass.
- By hand, the real router in a throwaway copy with cloned models and 48 kHz audio: v3, Ultra, Cohere and
  Whisper Turbo; overlapping dictations; helper killed and frozen; quick switching; switching
  mid-dictation; download then automatic load; silence and noise; deleting the model in use.
- `make build` with and without the MLX helper; both pass `codesign --verify --deep --strict`.

## Follow-ups / known gaps
- Not clicked through in the installed app; Settings → Models was only rendered offscreen.
- Not dictated with: Whisper v2 and v3, Qwen3-ASR, Parakeet RNNT and v2, Granite (same code path).
- The chosen model stays in memory: about 5 GB for Cohere, up to 14 GB for Granite.
- A frozen model delays that dictation until the deadline.
- Stacked on #0022, which is stacked on #0021; merge in order.
