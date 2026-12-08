# Jev checks

Jev checks are cheap yes/no questions about one sentence, answered by Google's Gemini Decisions API (model `gemini-decision-1`, questions of type `noul`). The model judges one sentence at a time and never sees the rest of the chat. All of it is in `app/jev.py`; `ask()` is the one function that calls the API. "Jev" is only the name of the checks here; there is no Jev or treg service any more.

| Function | Use it for | Returns |
| --- | --- | --- |
| `jev.ask(questions)` | Many yes/no checks at once. A question is `(sentence, check)` or `(sentence, check, subject)`; `check` is a key of `jev.CHECKS`, add a key to add a check. Never call it from a feature (below). | `Decision(answers, input_tokens)`: a `bool` per question and the tokens billed. Raises `JevUnavailable` when no key is set, a request fails or an answer is missing. |
| `jev.guardrail_hits(db, user_id, text)` | Draft guardrail on an outgoing message. | The checks hit, from `denies_ai`, `protected_trait`, `overpromise`, `plays_on_insecurity`. Empty means safe to send. |
| `jev.read_hits(db, user_id, text)` | Limits of the match read, on one inference's value and evidence. | The checks hit, from `about_other_person`, `guesses_protected_trait`, `targets_insecurity`. |
| `jev.handover_hits(db, user_id, text)` | Handover trigger on an incoming message. | The checks hit, from `asks_if_ai`, `logistics`, `place_or_exclusivity`, `personal_info`, `sensitive`. Empty means no handover. |
| `jev.is_hot_lead(db, user_id, text)` | Hot-lead triage on a draft. | `bool`: the draft deserves a live push. |
| `jev.dealbreaker_hit(db, user_id, bio, dealbreakers)` | Swipe pre-filter on a candidate's bio. | The first dealbreaker the bio shows, else `None`. `None` too when the checks could not be asked: the cheap model then screens the profile. With `strict=True` it raises `JevUnavailable` instead; swipe autopilot uses that. |

- The functions split the text into sentences and ask about each. A check is hit if any sentence hits it.
- **One request per function call:** every question one function asks (all its checks times all the sentences) goes out in one Decisions API request. Each sentence is written once into the request's `input` with an id (`<sentence id="s1">`), and each question (`q1`, `q2`, ...) names the sentence it judges by that id. A probability of 0.5 or more is yes. The API takes at most 1,000 questions per request (`jev.MAX_QUESTIONS`); more are split over several requests.
- Results are stored with the row. `messages.handover` is set for a new message from `them`, by `POST /cards/{id}/messages` and by `upsert_message`, if the user has not answered it yet and it is at most a day old. It is `null` (not checked) for an older or answered message and for the user's own messages. `drafts.guardrail` and `drafts.hot_lead` are set when a draft is written, and `PATCH /drafts/{id}` runs the guardrail again on the edit. The routes return these fields.
- Never send a draft unattended whose `guardrail` is not an empty list: `queue_send(..., unattended=True)` enforces it. Code that sends any other text must call `jev.guardrail_hits()` on it first.
- Fail closed: when no key is set, a request fails (including a 400 for input Google blocks) or an answer is missing or not a probability, `guardrail_hits` and `handover_hits` return `["unavailable"]`, which counts as a hit, and `is_hot_lead` returns `False`. Nothing is sent unattended without the checks.
- The owner sets one variable for the API and the worker; Compose passes it through from your shell or `.env`. Until it is set, every check fails closed as above.

| Variable | Fill in |
| --- | --- |
| `GEMINI_API_KEY` | A Gemini API key from Google AI Studio. It is sent as the `x-goog-api-key` header to `https://generativelanguage.googleapis.com/v1beta/decisions`. |
| `GEMINI_DECISION_MODEL` | Optional. The model, default `gemini-decision-1`. |

- **Privacy: real match data needs a paid key.** On Google's free tier, the text sent may be read by human reviewers and used to improve Google's products. Use a free-tier key only for tests and demos on made-up chats. Before any real match's messages or bios are checked, the key must belong to a Google Cloud project with billing enabled (paid tier), where Google does not use the data that way. The code cannot tell the two apart, so this is on the owner.

- **Cost and cap:** every function but `ask()` takes `db` and `user_id` first, because the checks are paid from the user's AI budget (see "Calling Claude"). Each function records its request as one row in `llm_calls` (purpose `jev`, `input_tokens` from the response's `usage.total_tokens`, cost = tokens times `jev.PRICE_USD_PER_MTOK` per million). Only input is billed; `PRICE_USD_PER_MTOK` is the paid-tier price from Google's pricing page in December 2026 ($0.10 per million). While the month's spend is at the cap the API is not called and every check fails closed as above. So at the cap each new message from a match hands its card over, and those cards stay paused until the user answers or hands back. Never call `ask()` directly from a feature: the call would be neither capped nor recorded.
- Not yet run against the real API: the request and response shapes follow Google's Decisions API reference. Make one real call with a key before relying on the checks.
- Tests never reach the API: the autouse `jev` fixture in `tests/conftest.py` replaces `ask()`. It answers no unless the sentence contains a phrase you list, `jev.yes["logistics"] = ["saturday"]`; `jev.asked` records each `(sentence, check)` and `jev.requests` each call. Each question is billed 10 tokens.
