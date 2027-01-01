# #0033 — add optional live dictation previews to the floating indicator

- Branch: `jv.dictation-preview` · Commits: 08b35e8

## Why
People want to see that their words are being captured before they finish speaking.

## What changed
General settings now offer an optional preview. It starts disabled. The default mode shows the latest sentence in a fixed area above the waveform. Entire dictation grows in 20% steps around the bottom centre until screen space runs out. Stopping or discarding clears the preview.

## Files touched
- Core includes timing, text accumulation, sentence selection and layout in DictationPreview.swift.
- AppDelegate and AudioCapture feed the selected transcription router. FloatingIndicator displays results. FormattingSettings and SettingsWindowController persist the choice.
- DictationPreviewTests covers both modes and the recording timeline.

## Decisions & trade-offs
The first meter activity starts attempts around 350 and 900 ms, followed by roughly two-second updates. Each six-second chunk is revised before its text is retained. This bounds inference cost but can split words. Final transcription still receives the full recording.

## Tests
The app target built and all 642 tests passed, including delayed sound, chunk boundaries and repeated expansion.

## Follow-ups / known gaps
Live latency across models and positioning near screen edges still need manual verification.
