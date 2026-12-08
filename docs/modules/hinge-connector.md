# Hinge connector

`app/hinge.py` reads your own Hinge account: your matches and their messages. It is **read-only by design**: it declares only `read_matches` and `read_messages`, so `call()` refuses `send`, `like`, `pass` and every paid item before anything reaches Hinge. Drafts for a Hinge chat stay in the review queue for you to copy. Hinge's terms do not allow this API use; see Risks in the spec.

Hinge has no website. Its phone app talks to `prod-api.hingeaws.net`, and its chat runs on [Sendbird](https://sendbird.com): every match is a Sendbird group channel, and a card's `external_id` is that channel's URL. One sync does:

1. `POST https://prod-api.hingeaws.net/message/authenticate` with `{"refresh": false}` and the Hinge bearer token: Hinge answers with a Sendbird JWT.
2. Opens Sendbird's websocket with that JWT (`SENDBIRD-WS-TOKEN` header) and reads its first frame, `LOGI{...}`, for a session key. The socket is closed straight away.
3. `GET /v3/users/{identity_id}/my_group_channels` on Sendbird's REST API with that `Session-Key`, page by page: the matches.
4. For each match whose newest message is not stored yet, `GET /v3/group_channels/{channel_url}/messages`, from the start, 200 at a time.

The connector never calls Hinge's `/auth/refresh`: a refresh kills the old token at once, and the app would have to store the new one before anything else. When the token expires, one sync fails with `401`, Hinge becomes copilot-only with an alert, and you sign in again.

## Sign in and connect

Hinge has no web session to copy a token from, so `app/hinge_login.py` signs in the way the iPhone app does. On a computer with this repository:

```sh
uv run python -m app.hinge_login +15555550123
```

Hinge texts you a code; type it. A new device may also get an emailed code (Hinge answers `412`); type that too. It prints one line of JSON: `token`, `identity_id`, `install_id`, `device_id`, `session_id` and `expires`. That line is a password for your Hinge account. Paste all of it under You > Connected apps > Hinge > Connect, or send it from the computer:

```sh
jq -n --arg token '<the printed line>' '{token: $token}' | curl -X PUT http://localhost:8000/connectors/hinge/token \
  -H "Authorization: Bearer $API_TOKEN" -H "Content-Type: application/json" --data-binary @-
```

`PUT /connectors/hinge/token` answers `422` when the pasted text is not that JSON (`HingeConnector.token_problem()`), and stores nothing.

**Risk to check on the first sign-in:** the script registers as a new iPhone. Hinge may sign your phone out, or sign this session out when you next open Hinge on your phone. If either happens, note it here: the fix would be to capture the phone's own token instead (below).

## Assumptions to confirm against your real account

Built from public reverse-engineering write-ups ([squeaky-hinge](https://github.com/radian-software/squeaky-hinge), [hinge-client](https://github.com/Stupidoodle/hinge-client)), never run against Hinge. The fixtures in `tests/fixtures/hinge/` are written by hand in that shape; they are not recordings.

| Assumption | Used for |
| --- | --- |
| Sign-in: `POST /identity/install` `{"installId"}`, then `POST /auth/sms/v2/initiate` `{"deviceId", "phoneNumber"}`, then `POST /auth/sms/v2` `{"installId", "deviceId", "phoneNumber", "otp"}` answers `{"token", "identityId", "expires"}` | `app/hinge_login.py` |
| A new device gets `412` `{"caseId", "email"}`, answered by `POST /auth/device/validate` `{"installId", "deviceId", "code", "caseId"}` | Email check |
| Hinge accepts the iOS headers in `hinge_headers()` with app version `9.82.0`, build `11616`. If it starts refusing (`426`, or a "please update" body), raise `APP_VERSION` and `BUILD_NUMBER` | Every Hinge request |
| `POST /message/authenticate` `{"refresh": false}` answers `{"token": <Sendbird JWT>, "expires"}` | Step 1 |
| The Sendbird app ID is `3CDAD91C-1E0D-4A0D-BBEE-9671988BF9E9`, and the websocket answers a valid JWT with `LOGI{"key": ...}` first | Step 2 |
| The Sendbird user ID is the Hinge `identityId` | Channel list, telling senders apart |
| `my_group_channels` answers `{"channels": [...], "next": "..."}`, with `next` empty on the last page and sent back as `token` | Paging |
| `show_empty=true` lists matches nobody has written to yet: Hinge opens the channel at the match | New matches as cards in `matched` |
| A channel has `channel_url`, `members` (`user_id`, `nickname`) and `last_message` (`message_id`) or `null` | Card `external_id`, name, `last_message_id` |
| The other member's `nickname` is their first name | Card name (falls back to "Hinge match") |
| An unmatched person's channel is frozen (`freeze: true`) and should not become a card | Skipped |
| Messages come oldest first from `message_ts`, `next_limit` at a time; `include=true` repeats the message at `message_ts` | Paging, de-duplication by `message_id` |
| A text message has `type: "MESG"`, `message_id`, `message`, `user.user_id` and `created_at` (milliseconds) | Message `external_id`, body, sender, time. Photos and voice notes (`FILE`) and Hinge's notices (`ADMM`) are left out |
| An expired Hinge token gives `401` | Fallback to copilot |
| One sync every 15 minutes does not trip Hinge's or Sendbird's limits | `SYNC_INTERVAL` |

## Confirm with a capture

To check the table against the real app instead of guessing, record your phone's Hinge traffic once: run mitmproxy (or Proxyman or Charles) on the Mac, point the iPhone's Wi-Fi proxy at it, trust its certificate on the phone, open Hinge and a chat, and save the flows (`mitmdump --set hardump=/abs/hinge.har`). `rea inspect-web-network-capture /abs/hinge.har har --json` in the `research-engine` checkout lists each request's host, headers, paths and response fields. Hinge may pin its certificates, in which case the capture shows only failed handshakes. The capture holds live tokens and messages: keep it on the Mac.
