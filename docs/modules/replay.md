# Replay test

`app/replay.py`. Run on the server: `uv run python -m app.replay <user_id> [--samples 20] [--ablate] [--seed 1]`.

- **What it answers.** Whether personas, example moments and look-alikes make drafts sound more like the user in the moment, and what each is worth, so their thresholds and boosts (`personas.SURE`, `moments.OUTCOME_BOOST`, `PERSONA_BOOST`, `LOOKALIKE_BOOST`, `lookalikes.MIN_SIMILARITY`) can be tuned on real data rather than guessed.
- **Samples** (`samples()`): replies the user really sent in imported past chats that led to a date or a number, one per run of the user's messages, picked at random with a fixed seed so runs compare.
- **Variants** (`variants()`, `drafts.Variant`): `baseline` (none of the learned parts) and `full` (all of them); `--ablate` adds `no_personas`, `no_moments` and `no_lookalikes`. No variant runs the guardrail or hot-lead checks.
- **One draft** (`draft_again()`): a throwaway card holds the chat up to the reply, with the source card's profile and vibe when the past chat was copied from a card. `draft_for()` writes the draft with `offer=False`, leaving out the replayed past chat from moments and example chats and its card from look-alikes. Everything runs in a savepoint that is rolled back, so no card, draft or persona pick is left. Claude's cost is still recorded and counts toward the budget: about one or two draft calls per sample and variant.
- **Score:** `meaning`, cosine similarity of the draft's and the real reply's embeddings (the moments model); `length`, shorter word count over longer; `beats_baseline`, the share of samples where the variant was closer in meaning than the baseline.
- **What it does not show:** close to the real reply means "sounds like the user", not "would have worked better". The style profile and the persona notes were written from every chat, the replayed one included, so the baseline is a little better than it would be for a new user.
