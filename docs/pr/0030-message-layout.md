# #0030 — Lay out dictated messages like emails in the coding prompt

- Branch: `jv.message-layout` · Merged: not yet · Commits: 21ecad1

## Why
The user dictates emails and chat messages with the default Coding preset, and "hi Sam … regards Jayanth"
came out as one run-on line.

## What changed
- A dictation that opens with a greeting to a named person and ends with a sign-off and a name is laid out
  like an email: greeting, blank line, message, blank line, sign-off, name. Otherwise nothing changes.
- "kebab-case X Y" and the mis-hearings "kebab-K" / "kebab-k" also produce `x-y`.

## Files touched
- Core: `Prompts/coding.md` (new `<message_layout>` section, two examples, and an opening line that no
  longer says the output always goes into Cursor).
- Tests: `PromptPresetTests` (section list and pinned hash), `evals/cases/coding.jsonl` (19 cases).

## Decisions & trade-offs
- **In the coding prompt, not the Email preset.** `email.md` is a separate preset that has to be selected,
  and it has no greeting or sign-off rules.
- **Both a greeting and a named sign-off are required,** so coding prompts that start with "hey" or end
  with "thanks" keep their shape.
- `EmailDictation` is separate: it handles "write an email to Sam saying …" in code, and only when full
  cleanup is on.

## Tests
- `make test` passes.
- The new eval cases, 2 runs each, on-device model, full cleanup off: 30/38 pass, against 16/38 with the
  old prompt. Emails laid out correctly: 7 of 9, against 0 of 9.
- By hand: the user tested it in the app.

## Follow-ups / known gaps
- **Existing users keep the old prompt** until they click Reset to Preset. Choosing a preset saves a copy of
  its text in `customInstructions`, and that copy is what's sent. Saving the text only when it's edited,
  with a migration for unedited copies, would fix it.
- The "cheers" case stays on one line, and the "hey Tom … thanks" case is only partly laid out. Doing
  the layout in code would be more reliable than the small on-device model.
- "Tuesday no wait Wednesday" keeps both days, with the old prompt too.
- Regression: "the signature should say kind regards and then the sender's name" becomes a sign-off.
- Groq and OpenRouter models weren't evaluated.
