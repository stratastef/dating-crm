# Match style

`app/match_style.py`. No routes and no table: the match style is measured from the card's messages each time a draft is written, so it is never stale and costs no Claude call.

- **What it is.** The style profile (see "Voice") is how the user writes. The match style is how one match writes. A draft keeps the user's voice and meets the match on length, emoji and energy.
- `measure(bodies)` takes the match's messages (`sender = 'them'`), oldest first, and reads the newest `RECENT` (20). It returns a `MatchStyle`: `messages`, `median_words` (emoji are not words), and the share of messages with emoji, a question mark, no capital letter, an exclamation mark and a laugh (`haha`, `lol`, 😂). Under `MIN_MESSAGES` (3) it returns `None`: there is too little to go on, and the draft is written from the style profile alone.
- **Bounds.** `max_words` is `LENGTH_FACTOR` (2) times their median, never under `FLOOR_WORDS` (12). A match whose recent messages have no emoji gets drafts with none. Capitals, humour and punctuation are described to Claude but not checked: they belong to the user's voice.
- `prompt_lines(style)` is the `<match_style>` block of the draft prompt: what was measured and the bounds.
- `misses(body, style)` lists where a text falls outside the bounds: `too_long`, `emoji`. `draft_for()` uses it for the style check (see "Drafts"). Every draft path goes through `draft_for()`, so copilot drafts, chat autopilot and screenshot import are all held to it.
- The match read's `texting_style` (see "Match read") is Claude's description of the same thing, made on request; the match style is the measurement behind it, made on every draft.
