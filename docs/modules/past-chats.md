# Past chats

Routes and the `persona_notes` job are in `app/past_chats.py`; the tables are `past_chats`, `past_messages` and `persona_notes`.

| Route | Does |
| --- | --- |
| `POST /past-chats/text` | Import a pasted chat or an export such as WhatsApp's `.txt`. Body: `{"text", "app", "name", "my_name"}`; only `text` is required (at most 100,000 characters). `my_name` is how the user appears in the export. |
| `POST /past-chats/screenshots` | Import one screenshot of a chat (body: the image, as `POST /screenshots`). `?past_chat_id=` adds it to that chat; send a long chat's screenshots oldest first. The image is not kept. |
| `POST /past-chats/from-cards` | Copy chats already synced from a connected dating app into past chats. Body: `{"card_ids": [..]}`, or `{"all": true, "app": "tinder"}` (`app` optional). Cards with no messages are skipped. |
| `GET /past-chats` | The user's past chats, newest first. |
| `GET /past-chats/{id}` | One past chat with its `lines` (`sender`, `body`). |
| `PATCH /past-chats/{id}` | The user's outcome. Body: `{"outcome": "date"}` (or `null`). |
| `DELETE /past-chats/{id}`, `DELETE /past-chats` | Delete one, or all of them and the persona notes. |

- **What it is.** A chat the user imports during onboarding (or later) so GoodHour learns their language and what works for them. It is never a card: the pipeline, sync, autopilot, the dashboard and Today never see it, and nothing is sent to anyone.
- A past chat is `{"id", "app", "name", "outcome", "outcome_evidence", "outcome_by", "persona", "card_id", "messages"}`. `messages` is the count. `card_id` is the card it was copied from, null for a pasted or screenshotted chat.
- **From a connected app:** `from-cards` copies each card's messages (both sides) into a past chat linked to the card, so the connector's history is learned from like any import. Copying a card again refreshes the same past chat. Labelling runs in a `label_past_chat` job per chat, so the answer has `outcome: null` and the label arrives on `GET /past-chats`. Purging or deleting the card deletes the copy. A copied card counts once in search (see "Moments") and in `similar_chats()`.
- **Reading:** Claude splits the text or screenshot into `me` and `them` messages (`purpose` `past_chat_read`). A reply that is not usable is `502`, no messages is `422`; nothing is stored then.
- **Labelling:** after every import a second call (`past_chat_label`) writes a `lesson` (what in the user's messages made it go well or fizzle, one or two sentences) and guesses `outcome` (`date`, `number` for swapped numbers or moved to another messenger, `fizzled`, `unmatched`, or null), the line it rests on and the `persona` the user took (a name from `personas.PERSONAS`, else null). `outcome_by` is `engine` until the user sets it with `PATCH`; from then on Claude's guesses never overwrite it. A failed label call keeps the chat unlabelled.
- **Both sides are stored as written,** the owner's choice (2026-12-07). Deleting a chat deletes its messages.
- **What learns from it.** Every import, outcome change and delete queues the style profile (`voice_profile`) and the persona notes (`persona_notes`), one waiting job each.
  - Style profile: the user's messages from past chats that went well (`date` or `number`), at most 100, under `<messages_that_worked>`, weighed most (see "Voice").
  - Persona notes: the job reads lessons, not whole chats, so its cost stays flat as chats pile up: the newest `LESSONS_PER_GROUP` (10) for each outcome group (worked, fizzled) and persona, plus the newest 3 chats that went well cut to their newest 30 messages, as wording examples. It writes how this user does each persona and what to avoid. They replace the last notes; a persona Claude invents is dropped. `personas.notes()` reads them and the draft prompt carries them (see "Personas", "Drafts").
  - Examples: each import is cut into moments for drafts to search (see "Moments"); `similar_chats()` includes past chats that went well as the fallback (see "Voice").
- **Not built:** iMessage, except by screenshots (iOS gives apps no access to Messages history); dating-app data exports ("download my data") until the format is confirmed from a real file; a setup step on the phone; the phone screens.
