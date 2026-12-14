# #0021 — Compare speech models on your own recordings

- Branch: `jv.model-comparison` · Merged: not yet · Commits: 398442b, 84a4314, 833fb26

## Why
Dictation uses Parakeet v3 or Apple Speech, and there was no way to tell whether another model would
do better on the user's own voice. The user wanted to replay saved recordings through two models,
see where the transcripts differ, judge which is right, and compare memory, CPU and GPU use.

## What changed
- Settings → Models has a **Compare Models…** button that opens a Compare Models window.
- Setup: two different models, a percentage of recordings and a language. The app picks that share of
  the recordings at random and runs both models over the same ones.
- Review: recordings that differ, biggest difference first, with differing words highlighted and
  playback. Names are hidden and the sides shuffled until a recording is judged; a toggle shows them.
- Results: judgement totals, disagreement, speed, load time, peak memory, Neural Engine memory, CPU,
  GPU and energy. Hidden during blind judging, because speed gives the models away.
- Models: Apple Speech, Parakeet v3, Parakeet Ultra, Parakeet v2. Nothing downloads until the user
  clicks Download.
- Settings → Storage lists saved comparisons and comparison models, and can delete them.
- Closing Settings keeps the Dock icon while the comparison window is open.

## Files touched
- Core: `ComparisonModel`, `RecordingSample`, `SplitMix64` (moved out of `AudioVariations`),
  `BlindOrder`, `WordAlignment`, `ComparisonSummary`, `ResourceUsage`, `TranscriberMessage`.
- Helper: `Sources/Transcriber` (`ttm-transcriber`).
- App: `ComparisonRunner`, `ComparisonStore`, `ComparisonModelLibrary`, `TranscriberHelper`,
  `ProcessResources`, `ModelComparisonWindowController`, `ModelComparisonView`,
  `ComparisonResultsView`, `DockPresence`; small changes to `ModelsView`, `StorageView`,
  `SettingsWindowController`, `AppDelegate`, `TranscriptionStore`, `TranscriptionsView`.
- Build: `Package.swift`, `Makefile` (bundles and signs the helper in `Contents/Helpers`).
- Docs: `README.md`, `CLAUDE.md`.

## Decisions & trade-offs
- **Comparison only,** at the user's choice. Dictation's model picker, history and metrics are
  untouched; comparisons have their own `model_comparisons.sqlite`.
- **Both models are always re-run.** Saved recordings are 32 kbps AAC, not the live audio, so even
  Parakeet v3 doesn't reproduce its own saved transcripts. The saved one is only a reference.
- **"Differs", never "accuracy".** There is no ground truth except the user's judgement.
- **One helper process per model, one at a time.** Usage belongs to one model, a crash can't take
  dictation down, and two models are never in memory together.
- **Helper in the main package,** not a separate one as first planned: FluidAudio is already a
  dependency here.
- **Apple Speech can't use the helper.** macOS runs it in `localspeechrecognition`, so its usage is
  read from that process, labelled approximate, with no GPU figure shown.
- **GPU time** comes from an undocumented IORegistry entry (`accumulatedGPUTime`) and shows "—" if it
  can't be read. Parakeet runs on the Neural Engine, so its GPU time is 0. macOS gives no Neural
  Engine utilization without root, only memory.
- **A clip that crashes the helper is recorded as failed** and not retried on resume, so one bad
  recording can't block a comparison.
- `ComparisonResultsView` needs its `ProgressView` placeholder: `onAppear` never runs on an empty
  `Group`, so without it the data never loads and the page stays blank.

## Tests
- New Core tests for each type above. `swift test`: 511 pass.
- By hand, through the real runner and helper on real recordings, using a throwaway harness:
  v3 vs Apple (48 recordings); v3 vs Ultra (193) twice, with 0 of 386 transcripts changed between
  runs; stop and resume; dictating mid-run; helper killed mid-run; cancelled and full Ultra
  download; a missing model, which fails without downloading.
- Baseline: v3 re-run differs from its saved transcripts by about 1.5% of words, ignoring case and
  punctuation. Differences near that size mean little.
- CPU time matches `ps`. `make build` output passes `codesign --verify --deep --strict`.
  The signed helper, copied out of the build folder with FluidAudio's resource bundle hidden, loads
  and runs v3 and Ultra.

## Follow-ups / known gaps
- The window was only rendered offscreen. Clicking through it in the installed app, keyboard
  shortcuts, playback, the Dock behaviour and deleting from Storage are untested.
- In the offscreen renders the selected Review tab had no visible label. Probably a rendering
  artifact; check it in the app.
- Load time is several seconds (up to 13 s seen) the first time macOS prepares a model and about 0.1 s
  afterwards, so compare it only between repeat runs.
- Parakeet v2 was not downloaded or run.
- No warning when a model needs more memory than is free; all current models are under 1 GB.
- Next: Whisper, Qwen3-ASR, Cohere Transcribe, Parakeet RNNT and Granite Speech. They need an MLX
  helper built with Xcode, because `swift build` can't compile MLX's Metal shaders.
