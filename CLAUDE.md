# TalkToMyMac

macOS menu-bar dictation app (Swift 6, SwiftPM, macOS 26+). Speech is transcribed on-device
(Apple `SpeechAnalyzer`, Parakeet via FluidAudio, or an MLX model), optionally cleaned up by a formatter
(Foundation Models, Groq, or OpenRouter), and pasted at the cursor.

## Rules

- **Branching:** always create a branch prefixed with `jv.` (e.g. `jv.audio-ducking`) before
  making any changes to the repo. Never commit directly to `main`.
- **TDD:** always follow a red → green → refactor approach. Write a failing test first and
  confirm it fails (red), write the minimum code to pass (green), then refactor with tests
  still green.
- **PR docs:** every PR must add `docs/pr/NNNN-<slug>.md` (PR number zero-padded to 4 digits,
  slug = branch name without `jv.`) describing the change, following the template in
  `docs/pr/README.md`. It is an agent-readable history of the repo: record why the change was made,
  what changed, key decisions and trade-offs, tests, and known gaps. Create the PR first to get its
  number, then commit the doc to the same branch before merging. Keep it current if the PR changes.
- **UI:** all UI changes must adhere to Apple's Human Interface Guidelines for macOS 27.

## Layout

- `Sources/TalkToMyMacCore` — pure logic, no UI dependencies. **The app's only tested target**
  (`Tests/TalkToMyMacCoreTests`), so put testable logic here and keep the app target thin.
- `Sources/TalkToMyMac` — AppKit/SwiftUI app executable (views, audio, hotkeys, providers).
- `Sources/Transcriber` — `ttm-transcriber`, a helper that runs one downloaded speech model in its
  own process, for dictation (every model but Apple's and Parakeet v3) and for the Compare Models
  window, which measures its memory and CPU. Talks JSON lines (`TranscriberMessage` in Core); `make build` puts it in `Contents/Helpers`.
- `Sources/TranscriberLoop` — the request loop both helpers share.
- `transcriber-mlx/` — standalone package for `ttm-transcriber-mlx`, the same helper for models that
  run on MLX (Whisper, Qwen3-ASR, …). Needs Xcode's Metal toolchain, so `swift build` and `make build`
  don't compile it; `make build` bundles it if `make transcriber-mlx` has built it.
- `Sources/TalkToMyMacCore/Prompts` — built-in prompts as Markdown, compiled into `PromptLibrary`
  by `Plugins/PromptCompilerPlugin` (codegen in `Sources/PromptCodegen`, tested in
  `Tests/PromptCodegenTests`). Edit the `.md`, not Swift; see its README.
- `evals/` — standalone SwiftPM package that scores prompts against JSONL cases with the on-device
  model and the user's dictionary. Not part of the app build; see `evals/README.md`.
- `docs/pr` — one markdown file per PR; the repo's agent-readable history (see `docs/pr/README.md`).

## Commands

- `make test` — run unit tests
- `make eval SUITE=coding ARGS="--judge"` / `make eval-test` — run a prompt eval / the eval
  harness's own tests
- `make build` — build and sign `build/TalkToMyMac.app`
- `make run` / `make install` — launch / install to `/Applications` (both run `check-deps`)
- `make test-scripts` — test the installer and the release checks
- `make release VERSION=1.2.3` / `make publish VERSION=1.2.3` — build a release locally / put it on
  GitHub, which offers it to every user. Never publish without being asked. See `docs/releasing.md`
- `make transcriber-mlx` — build the optional MLX helper; rerun after changing it or `TranscriberLoop`
- `make setup-signing` — one-time; creates the "TalkToMyMac Dev" identity so Microphone and
  Accessibility grants survive rebuilds
