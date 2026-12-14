# #0024 — Add four models from the Open ASR Leaderboard

- Branch: `jv.leaderboard-models` · Merged: not yet · Commits: 1ceba36

## Why
The first model list (#0021, #0022) came from Artificial Analysis. The user pointed out that the Hugging
Face Open ASR Leaderboard (https://huggingface.co/spaces/hf-audio/open_asr_leaderboard) has open-weight
models it missed.

## What changed
- New: Cohere Transcribe 2.0 and 2.0 Nano, TheWhisper Large v3 Turbo, Musci-ASR 1.7B, for dictation and
  comparison. Download on request, as before.

## Files touched
- Core: `ComparisonModel`, `TranscriptionEngine`. Helper: `transcriber-mlx` (`MLXModel`).

## Decisions & trade-offs
- **Picked by:** open weights, under 4B real parameters, loads in the pinned libraries, commercial use
  allowed, and a lower average WER than Parakeet Ultra (6.56%). Read from v1.19.0, 12 December 2026.
- **The second Cohere models get no language when the chosen one isn't among their 14,** because the
  library crashes on it. They detect it instead.
- **Left out, under 4B and better than Ultra:** Odesa-1 Mini (5.53%), OrukQwen (5.97%) and Fluid Speech
  Pro (6.06%), whose weight layouts the library can't load without conversion; Oruk Fourier
  (non-commercial license); KrokoMusci (gated, custom license); Hojo-ASR v1.5 (no Swift runtime).
- **Left out, no better than Ultra:** Rumble-2 Flash, Qwen3-ASR 0.6B, Phonon-2.5, Granite TurboCTC, MOSS,
  Canary 1B v2 and others.

## Tests
- `ComparisonModelTests`, `TranscriptionEngineTests` cover the new entries. `swift test`: 525 pass.
- By hand, through the real helper, on 53 recordings (25.8 min, including the 15 longest). Three were
  empty for every model. None failed or cut a recording short:

| Model | Leaderboard WER | Speed (× real time) | Peak memory | Words unlike v3 |
|---|---|---|---|---|
| Cohere Transcribe 2.0 | 4.97% | 79 | 4.9 GB | 4.8% |
| Cohere Transcribe 2.0 Nano | 5.77% | 192 | 1.4 GB | 4.4% |
| TheWhisper Large v3 Turbo | 5.65% | 59 | 4.8 GB | 6.4% |
| Musci-ASR 1.7B | 5.70% | 27 | 5.8 GB | 5.2% |
| Parakeet Ultra (for reference) | 6.56% | 200 | not comparable | 3.6% |

- Two seconds of silence and of faint noise gave nothing, except "Yeah." from TheWhisper for the noise.

## Follow-ups / known gaps
- Not clicked through in the app. English recordings only.
- The leaderboard puts the older Whisper models (v3 8.24%, v3 Turbo 8.75%) well behind; they could go.
- Stacked on #0023.
