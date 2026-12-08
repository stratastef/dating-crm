# Personas

Routes are in `app/personas.py`; the table is `card_personas` (one row per card once a persona is set, deleted with the card).

| Route | Does |
| --- | --- |
| `GET /cards/{id}/persona` | The card's persona, who chose it, Claude's suggestion and the options. |
| `PUT /cards/{id}/persona` | The user chooses. Body: `{"persona": "witty"}`, or `{"persona": null}` to hand the choice back to Claude. An unknown name is `422`. |

- **What it is.** The approach a match's drafts take. The style profile (see "Voice") stays the user's voice and the match style (see "Match style") still bounds length and emoji; the persona decides what the draft is going for.
- **The options** are `PERSONAS` in `app/personas.py`, name and description: `playful`, `flirty`, `witty`, `sincere`, `chill`, `direct`. The description goes into the draft prompt and is what the app shows in the picker. Edit them there.
- A persona is `{"persona", "chosen_by", "reason", "suggested", "suggested_reason", "options"}`. `persona` is null until the first draft or the user's choice. `options` is the list of `{"name", "description"}`.
- **Automatic** (`chosen_by: engine`, the default): each draft asks Claude to pick the persona that suits the match now, keeping the current one unless the chat calls for another, and to write in it. The pick and its `reason` become the card's persona. This is how a chat moves from playful to sincere without the user doing anything.
- **The user's choice** (`chosen_by: user`): the persona holds. Each draft is written in it, and Claude names the one it would pick; when that differs it is stored as `suggested` with `suggested_reason`, for the app to offer. Accepting is the same `PUT` with the suggested name. A draft that agrees with the user's choice clears the suggestion. `null` hands the choice back: the persona stays until a draft switches it.
- **Confidence:** Claude gives `persona_confidence` (0 to 1) with each pick. The first pick sets the card's persona however unsure. After that an automatic persona switches, and a suggestion against the user's choice is stored, only at `SURE` (0.7) or more, so the persona does not flip from draft to draft. The prompt tells Claude the same bar.
- The pick comes in the draft's own reply (`DraftReply.persona`), so it costs no extra call. `record_pick(db, user_id, card_id, name, reason, confidence)` stores it and returns the persona the draft was written in, which is stored on the draft as `persona`. A name not in `PERSONAS` changes nothing. Every draft path goes through `draft_for()`, so copilot, chat autopilot and screenshot import all use and update it.
- The match read's `tone` (see "Match read") is still in the prompt as a hint; the persona is what the draft is told to write in.
- **Learned from past chats:** `notes(db, user_id)` returns what the `persona_notes` job wrote (see "Past chats"): for a persona, how this user does it, added to that persona's line in the prompt; under `AVOID`, what fizzled, which the draft prompt carries as `<what_fizzled>`.
