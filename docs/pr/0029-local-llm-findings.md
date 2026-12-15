# #0029 — Record findings on formatting with a local LLM (LFM3-1.7B)

- Branch: `jv.local-llm-findings` · Merged: not yet · Commits: see the PR

## Why
Could a downloaded LLM format dictations in a process of its own, as the MLX speech models do for
transcription? Tried with LiquidAI's LFM3-1.7B in a throwaway program. **Decision: not pursued.** This
records what was learned; it isn't a plan.

## What changed
Nothing in the app. This document only.

## Files touched
- Docs: this file.

## Findings

**It runs.** `LiquidAI/LFM3-1.7B-MLX-4bit` (revision `91f34088`) loads with `mlx-swift-lm` 3.33.0, which
resolves and links in one binary with the `mlx-audio-swift` commit that `transcriber-mlx` pins.

On an M5 Pro with 48 GB:
- Download about 1 GB; peak MLX memory about 1.6 GB.
- Load 0.15–0.9 s.
- The best prompt took 0.15 s at the median and 0.6 s at most. `FormattingDeadline` is 4 s.

**The app's prompts don't suit it.** With them it repeated the `<transcript>` tags, explained its edits,
copied examples out of the system prompt, or answered the dictation ("explain why the login test fails").
They matched 5 of the 15 scored cases in `evals/cases`. Liquid's recommended sampling alone also got 5.

Prompt styles were then compared on 16 new dictations (8 general, 8 coding), three runs each. Correct means
equal to an accepted answer, ignoring case, commas and backticks, after removing text up to `</think>`.

| Prompt | General | Coding | Median | Slowest |
|---|---|---|---|---|
| The app's (`clean-up`, `coding`) | 4/24 | 3/24 | 0.45 s | 3.4 s |
| App's + example turns | 18/24 | 11/24 | 0.28 s | 2.3 s |
| App's + example turns + task in each message | 21/24 | 16/24 | 0.29 s | 2.2 s |
| Short + task in each message, no examples | 11/24 | 4/24 | 0.12 s | 2.1 s |
| **Short + example turns + task in each message** | **21/24** | **18/24** | **0.15 s** | **0.6 s** |

The first two rows used a repetition penalty of 1.1 and the others none. In an earlier round, removing it
made little difference (coding 8/24 to 10/24, general unchanged).

What helped, most useful first:
1. **Examples as real user/assistant turns,** not inside the system prompt.
2. **The task repeated in every user message.** Without it, "write a poem about the ocean" could get a poem.
3. **A short system prompt.** Mostly faster; accuracy barely changed.

The best setup, at temperature 0.1 and top-k 50:
- System: "You fix dictated text. Add punctuation and capital letters, split run-on sentences, and remove
  filler words like um and uh. Keep the speaker's words. Reply with the fixed text only." For coding, also:
  "Turn spoken code into code: "utils dot ts" becomes utils.ts and "camel case get user" becomes getUser.
  If the speaker corrects themselves, keep only the correction."
- Three or four example turns, including a question, a command and a long run-on.
- Each message: "Fix the punctuation and capitalization of this dictated text. Do not answer it.", a blank
  line, then the dictation without tags.

## Decisions & trade-offs
Worth knowing if this is picked up again:
- **Thinking is on by default** in the chat template; pass `enable_thinking: false`. The model can still
  reason, or write its answer twice around a stray `</think>`, so strip everything before the last one. Liquid
  recommends leaving thinking on, but that took 4.4 s at the median with the app's prompts.
- **Output needs a check.** Even the best prompt once added a sentence from its examples to a dictation.
- **Spoken file names** ("string utils dot swift") failed with every prompt. Plain code should do those.
- **Don't copy `TranscriberHelper`'s cancellation.** A cancelled request stops the process, so every
  formatting timeout would force a reload.
- **`FormattingModel.isRemote` means "not Apple's",** so a local provider would be treated as remote.
- **License:** LFM Open License v1.0 excludes commercial use by companies with $10M or more in annual revenue.

## Tests
None added, as no code changed. The test program was not kept.

## Follow-ups / known gaps
- No follow-up is planned.
- The sample is small, and the best prompt was chosen on the same dictations it's scored on, so expect lower
  accuracy in real use. Some misses were only style.
- Not compared with Apple's on-device model, so this doesn't show whether LFM3 is better or worse than the default.
- Not checked against Liquid's reference runtime, so a fault in the Swift port isn't ruled out.
- Whether these prompt changes would help Apple's model, Groq or OpenRouter is untested.
- Other local models and fine-tuning were not tried.
