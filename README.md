# TalkToMyMac

A menu-bar dictation utility for macOS, built entirely on first-party Apple frameworks.

Three configurable voice shortcuts are available.

| Mode | Default | How it works |
|---|---|---|
| **Push to talk** | Fn | Hold while speaking; release to transcribe and paste. |
| **Toggle** | Fn+Space | Press to start, press again to stop and paste. |
| **Web Search** | Fn+Control | Hold to ask a question. Release either key to see a sourced answer. |

Pressing Space while holding Fn *latches* the push-to-talk recording into toggle mode, so
you can start hands-on and let go. A quick tap of Fn, or Fn used with another key
(Fn+Delete, Fn+←, …), is treated as normal Fn use and discarded.

A middle or side **mouse button** can also start and stop dictation, with any USB or Bluetooth
mouse. It's off until you set one in Settings. While set, the button no longer does its usual job
(such as Back) in other apps.

Fn shortcuts and the mouse button use an event tap, which needs the same permission as pasting (see
[Permissions](#permissions)). Set System Settings → Keyboard → "Press 🌐 key to" → **Do Nothing**, or tapping
Fn will also open the emoji picker / switch input source.

Press **Esc** to discard a recording, cancel a search, or dismiss the answer panel.

Your speech is transcribed on-device with Apple's `SpeechAnalyzer`, cleaned up on-device by
Apple Intelligence (`SystemLanguageModel` / Foundation Models), and pasted at the cursor.
Unless you turn on another speech model or a remote formatter, dictation makes no network calls. The
installed app does check GitHub for updates once a day, which you can turn off.

## Command Mode

In **Settings → Commands**, enter your TinyFish API key, test the connection and save it to
the login Keychain. Hold **Fn + Control**, ask a question and release either key. Use **Copy**
to put the answer on the clipboard. A source opens in your browser only when you click its link.
Command recordings and answers stay out of dictation history.

Search sends the transcribed question to TinyFish and may request page extracts from TinyFish.
By default Apple Intelligence summarizes the results on your Mac. Choosing Groq or OpenRouter
also sends your question, prompt and evidence to that provider. Configure its key in **Models**.
Choose the command shortcut, answer model and prompt independently of dictation in **Commands**.

## Install

On a Mac with Apple silicon and macOS 26 or later:

```sh
curl -fsSL https://github.com/goose42/TalkToMyMac/releases/latest/download/install.sh | bash
```

This installs to `/Applications` (or `~/Applications` if you can't write there) and opens the app.

- **Use the command rather than a browser download.** The app isn't notarized by Apple, so macOS blocks
  copies that come from a browser.
- **Updating:** the app checks once a day and shows "Update to …" in its menu when there's a new version. Nothing
  installs until you agree. Check yourself with **Check for Updates…**, or turn the daily check off in
  Settings → General. Running the command again also updates.
- **Uninstalling:** quit the app and move it to the Trash.

## Requirements

- Apple silicon and macOS 26 or later
- Xcode 26 or later to build from source (the Command Line Tools alone aren't enough). `make install`
  and `make run` check for it first — along with the active developer directory and the
  Xcode license — and open Xcode's App Store page if it's missing. Run `make check-deps`
  to check on its own.
- Apple Intelligence enabled (System Settings → Apple Intelligence & Siri) for LLM formatting;
  without it, transcription still works and delivers the raw (unformatted) transcript.

## Permissions

- **Microphone** — to record audio for dictation.
- **Speech Recognition** — used by the on-device `Speech` framework.
- **System & App Protection Override** (called **Accessibility** before macOS 27.3) — for auto-paste at the
  cursor, Fn shortcuts and the mouse button.

All of these are requested at launch, so you're never stopped mid-dictation. If you decline
or need to change one later, Settings → General shows whether pasting is allowed, with a button that
opens System Settings.

### If text doesn't paste

Each Mac has to be set up once; permissions don't carry over from another Mac.

**macOS 27.3 or later**

1. Open System Settings → Privacy & Security → **System & App Protection Override**. The separate
   Accessibility setting is only for assistive apps, so TalkToMyMac doesn't appear there.
2. If TalkToMyMac isn't listed, add it from your Applications folder.
3. Choose **Override System Protections**, then review and allow it.
4. Quit and reopen TalkToMyMac.

macOS warns that the app will be able to control your Mac and see all your data. That's what the permission
allows any app to do. TalkToMyMac uses it to paste, to notice its Fn and mouse shortcuts, and to read the
text box you're dictating into.

**Earlier versions:** turn on TalkToMyMac in Privacy & Security → **Accessibility**, then relaunch it.

## Installing from source

Copies built from source don't update themselves; run `make install` again after pulling.

```sh
make install     # creates the signing certificate if needed, builds, installs, launches
make uninstall   # removes /Applications/TalkToMyMac.app (settings and data are kept)
```

`make install` runs `make setup-signing` (a no-op if the certificate already exists), builds
the app, quits any running copy, and copies it to `/Applications/TalkToMyMac.app`. From
there it appears with its icon in Finder, Spotlight, and Launchpad, and can be managed from
System Settings (Privacy & Security, Login Items). Re-run it to update an installed copy.
Because both copies are signed with the same certificate, permissions granted once carry
over across reinstalls.

The icon comes from `Resources/AppIcon.png` (1024×1024), drawn by
`scripts/generate-icon.swift`. Replace the PNG, or edit and re-run the script, to change it.

## One-time setup: signing (do this first)

```sh
make setup-signing   # prompts for your login password
```

macOS TCC remembers permission grants against the app's *designated requirement*. With
ad-hoc signing that requirement is the binary's cdhash, so **every rebuild silently revokes
both Microphone and Accessibility access** — while the System Settings checkbox stays
visibly on, which makes it look like the app is broken.

`make setup-signing` creates a self-signed code-signing certificate named
`TalkToMyMac Dev` in your login keychain. `make build` picks it up automatically, producing
a requirement keyed to the certificate rather than the binary hash, so permissions survive
rebuilds. Without it, `make build` falls back to ad-hoc signing and prints a warning.

If you already granted permissions to an ad-hoc build, remove the stale TalkToMyMac entries
under Privacy & Security → Accessibility (System & App Protection Override from macOS 27.3) and → Microphone, then relaunch and re-grant once.

## Building

```sh
make build   # builds build/TalkToMyMac.app
make run     # builds and launches it
make test    # runs the TalkToMyMacCore unit tests
```

### More speech models

Dictation and Compare Models include Apple Speech and three Parakeet models as built. Eleven more
(Cohere Transcribe 2.0, 2.0 Nano and the first version, Whisper Large v2, v3 and v3 Turbo, TheWhisper,
Qwen3-ASR, Musci-ASR, Parakeet RNNT, Granite Speech) run on MLX, whose GPU code only Xcode can compile:

```sh
xcodebuild -downloadComponent MetalToolchain   # once, if it's missing
make transcriber-mlx                           # once, and after changing transcriber-mlx/
make install
```

Each model is 0.9 to 4.6 GB and downloads only when you click Download. To add another model, add it
to `ComparisonModel` and `TranscriptionEngine` and, if it needs special handling, to `transcriber-mlx/`.

## Prompts and evals

The built-in formatting prompts are Markdown files in `Sources/TalkToMyMacCore/Prompts`, compiled
into the app at build time. To measure a prompt change before shipping it, run the eval harness in
`evals/`. It runs a prompt over example transcripts with your dictionary and the on-device model,
then scores the outputs against the text you wanted:

```sh
make eval SUITE=coding                               # the built-in coding prompt
make eval SUITE=coding ARGS="--prompt draft.md --judge"   # a draft, with a model judge
```

See `evals/README.md` for the case format and options.

## Settings

Open Settings from the menu bar item (⌘,) to:

- Change either shortcut: click it and press the new combination (Esc cancels). A modifier
  is required, except for F1–F20 and Fn on its own (push to talk only). macOS can't detect clashes with other apps' shortcuts,
  so if one doesn't respond, something else probably owns it — pick another.
- Set a mouse button that also starts and stops dictation: click the field and press the button with
  the pointer over the Settings window (Esc cancels, ✕ removes it). Left and right can't be used.
- Check on-device Speech model status and trigger a download.
- Choose the speech model for dictation, and download or delete models, in Models.
- Compare two speech models on a random sample of your own recordings (Models → Compare Models…):
  differences are highlighted, you judge which is right without seeing the names, and speed,
  memory, CPU, GPU and energy are measured. Models are downloaded only when you ask.
- Enable deterministic cleanup: a model-free pass that drops fillers ("um"), self-corrections
  and stutters, turns spoken punctuation, numbers and "write an email to…" into text. It runs
  before LLM formatting, or on its own. The dictionary's sounds-like fixes always run, also
  without a model, and the LLM never sees the dictionary.
  If it replaced words in a dictation, the floating indicator shows how many; click it to
  switch any of them back to what you said. In a terminal, where a paste can't be fixed
  afterwards, the choices pop up before pasting instead, with Paste and Cancel buttons.
- Match the sentence around the cursor: a dictation into the middle of a sentence leaves out the
  capital letter and final period, and adds any missing spaces. Turn it off in General.
- Learn from your edits: fix a mis-heard word right after dictating it, and the floating indicator
  offers to add it to the dictionary. Turn it off in General.
- Dictate in a whisper: boost quiet speech before it's transcribed, turn the microphone's input
  volume up while recording, and make the waveform more sensitive. Each is off until you turn it
  on in Audio.
- Enable/disable LLM formatting and pick a preset (Clean Up, Verbatim, Email, Code Comment,
  or a fully custom system prompt).
- Enable/disable auto-paste at the cursor.
