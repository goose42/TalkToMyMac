# #0022 — Add seven MLX models to Compare Models

- Branch: `jv.comparison-mlx-models` · Merged: not yet · Commits: d21895f, 6c4248c

## Why
#0021 shipped the Compare Models window with only the models FluidAudio and macOS can run. The user
wanted the leading open-weight models from the Artificial Analysis speech-to-text benchmark that have
under 4B parameters and run on Apple silicon.

## What changed
- Seven more models: Whisper Large v2, v3 and v3 Turbo, Qwen3-ASR 1.7B, Cohere Transcribe, Parakeet
  RNNT 1.1B, Granite Speech 5.0 2B. They download only on request.
- The model menu is grouped into Ready to Use, Needs Downloading and Not in This Build.
- A downloaded model can be deleted from the Compare Models window, not only from Settings → Storage,
  where the user didn't find it.
- A warning when a model would use over half of the Mac's memory.
- Compare is unavailable with Automatic language when Cohere is chosen, as it can't detect one.
- `make transcriber-mlx` builds the optional helper; `make build` includes it if it exists.

## Files touched
- Core: `ComparisonModel` (MLX catalog, source, language and memory needs).
- Helpers: `Sources/TranscriberLoop` (loop moved out of `ttm-transcriber`), `transcriber-mlx/`.
- App: `TranscriberHelper` (helper per runtime), `ComparisonModelLibrary`, `ComparisonRunner`,
  `ModelComparisonView`, `StorageView`.
- Build: `Package.swift`, `Makefile`. Docs: `README.md`, `CLAUDE.md`.

## Decisions & trade-offs
- **Separate package built with `xcodebuild`,** because `swift build` can't compile MLX's Metal
  shaders. It's optional so the app still builds without the Metal toolchain.
- **The helper is a nested `.app`,** so its Metal library sits in `Resources`, where MLX looks and
  where code signing accepts it.
- **Everything is pinned to a commit:** `mlx-audio-swift` and each model's files, so two comparisons
  of one model use the same weights.
- **Files go straight into the app's Models folder,** not Hugging Face's cache, and no token is sent.
  Loading first checks every file exists, because some loaders download what's missing.
- **Whisper uses the `-asr-fp16` conversions.** The `-mlx` ones for v2 and v3 are `.npz`, which the
  library can't load.
- **Cohere gets 35-second chunks.** That's the model's limit, but the library defaults to 20 minutes,
  which silently dropped over half of a 97-second recording.
- **Granite gets `sourceLanguage`, not `language`,** which would ask it to translate. It also has to
  be told to punctuate.
- **MLX's cache is limited to 256 MB.** Unlimited, Parakeet RNNT peaked at 30 GB instead of 4.2 GB,
  at no gain in speed.
- **Left out:** models over 4B parameters (including Voxtral Mini, really 4.68B), Canary Qwen 2.5B
  (`mlx-audio-swift` supports only the original Canary, without the Qwen language model), and
  WhisperX, a pipeline around Whisper.

## Tests
- `ComparisonModelTests`: pinned revisions, required files, language need, memory warning.
  `swift test`: 514 pass. The MLX helper has no automated tests; it needs the models.
- By hand, through the real runner, against Parakeet v3 on 53 recordings including the 15 longest.
  No failures or empty results:

| Model | Speed (× real time) | Peak memory (decimal GB; the app shows binary) | GPU time | Words unlike v3 |
|---|---|---|---|---|
| Cohere Transcribe | 86 | 5.0 GB | 12 s | 5.2% |
| Whisper Large v3 Turbo | 78 | 2.5 GB | 15 s | 6.7% |
| Parakeet RNNT 1.1B | 58 | 4.2 GB | 17 s | 6.4% |
| Whisper Large v2 | 32 | 4.1 GB | 35 s | 6.3% |
| Whisper Large v3 | 32 | 4.1 GB | 35 s | 6.0% |
| Qwen3-ASR 1.7B | 28 | 5.3 GB | 41 s | 5.0% |
| Granite Speech 5.0 2B | 18 | 14.2 GB | 58 s | 6.5% |

- `make build` with and without the helper; both pass `codesign --verify --deep --strict`.

## Follow-ups / known gaps
- Not clicked through in the installed app; the form was only rendered offscreen.
- Stacked on #0021: rebase onto `main` once that merges, especially if it's squash-merged.
- The grouped model menus have never been opened, only compiled.
- Tested in English only.
- Parakeet RNNT writes no capitals or punctuation, so judge it with punctuation ignored. It also
  missed about a fifth of one 69-second recording.
- The language list is Parakeet's 25, though Whisper, Qwen3-ASR and Cohere support others.
