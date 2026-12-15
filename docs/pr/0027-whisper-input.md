# #0027 — Add settings for dictating in a whisper

- Branch: `jv.whisper-input` · Merged: 2026-12-15 · Commits: `473abf3`

## Why
The user wants to dictate in a whisper. The app passed microphone samples to the speech model with no
gain, and the waveform drew anything below -50 dBFS as silence.

## What changed
Settings → Audio has a **Whispering** section with three toggles, all off by default and read at the
start of each recording (the boost, when it's processed):
- **Boost quiet speech** amplifies quiet recordings before transcription. Saved recordings stay raw.
- **Raise microphone input volume** turns the recording microphone up to full, then restores it on stop,
  cancel or quit.
- **More sensitive waveform** shows sound down to -65 dBFS. Display only.

## Files touched
- Core: `AudioLeveler`, `AudioLevel` (with `MeterRange`), `InputGain` (new); `Protocols`, `RecorderController`,
  `AudioVariations` (`Biquad` is no longer private).
- App: `InputVolumeBooster` (new), `AudioCapture`, `AudioDevices`, `SystemAudioMuter`, `AudioSettingsView`,
  `FormattingSettings`, `AppDelegate`.
- Tests: `AudioLevelerTests`, `AudioLevelTests`, `InputGainTests` (new), `RecorderControllerTests`.

## Decisions & trade-offs
- **The leveler fills the pipeline's unused `denoiser` slot.** `denoise` now takes the sample rate, which the
  100 Hz high-pass filter needs.
- **One gain for the whole clip,** aiming for -20 dBFS and capped at 30 dB, with a soft limiter for peaks.
- **It declines to act** on speech at or above -35 dBFS, and unless at least eight 20 ms frames stand 6 dB above
  the quiet ones. Boosted room noise can make speech models invent words.
- **Input volume is raised after capture starts,** so a slow device can't delay the first words. It applies to
  the device being recorded, which may not be the system default.
- **`AudioDevices.device(uid:)` uses CoreAudio's UID lookup** instead of scanning devices, keeping the promise
  of built-in-microphone-only mode.
- **No noise suppression:** whispers resemble noise, so it can erase them.

## Tests
- `make test`: 594 pass. `swift build` succeeds.
- Leveler tests use synthetic noise bursts, not recorded speech. An optimized build levelled two minutes of
  48 kHz audio in about 0.02 s (measured before the -35 dBFS and eight-frame checks were added).
- A read-only check found the MacBook Pro's built-in microphone has a settable input volume; an iPhone
  microphone had none.
- The user tried it by hand and reported that it works; which toggles and microphones were covered isn't recorded.

## Follow-ups / known gaps
- The -35 dBFS cutoff (`AudioLeveler.quietThreshold`) is an estimate.
- A crash mid-recording leaves the microphone's input volume at full.
- Compare Models and the pronunciation recorder use unboosted audio.
