# Today

The first screen (ADR 0005): what the user has to do, by time. All in `app/today.py`; the app's screen is `ios/DatingCRM/Screens/TodayView.swift`.

| Route | Does |
| --- | --- |
| `GET /today` | `{"review", "setup", "overdue", "today", "coming_up"}`: the review summary, the setup summary and the three groups. |

- **Review summary.** `review` is `{"count", "hot"}`: how many items wait in the review queue and how many of them are hot leads. It is counted from `GET /queue` itself, so Today, the Review tab badge and Review never disagree. Today shows review items only as this one row, so no item appears twice.
- **Items.** Each item is `{"kind", "card", "starts_at", "due_date", "days_late"}`. `card` is the card with its card summary (see "Cards and messages"). Kinds:
  - `date`: a confirmed calendar hold (see "Google Calendar holds"), with `starts_at`. Holds that were only offered are left out.
  - `next_action`: a card's next action with its due day in `due_date`. A due day without a next action is left out.
  - `stalled`: a Stalled card, which the app offers to revive or archive (the card's `suggested_actions`).
  - `rate_date`: a Dated card with no rating.
- **Groups**, by the user's day in the user's time zone:
  - `overdue`: next actions past their due day, most days late first, each with `days_late`. A next action due today is not overdue.
  - `today`: confirmed dates starting today, by time; next actions due today; then Stalled cards and Dated cards with no rating.
  - `coming_up`: confirmed dates and next actions on the next seven days, by day, dates first on each day.
- Archived cards are never on Today, even with a next action or a confirmed date.
- **Time zone.** The app sends the phone's time zone on each launch with `PATCH /settings {"time_zone": "Europe/Berlin"}`; an unknown name is `422`. It is `UTC` until the app first sends one. `user_zone(db, user_id)` in `app/settings.py` returns it as a `ZoneInfo`: use it for anything that follows the user's day or hour. The clock is `app.today.now`; tests replace it (fixture `clock` in `tests/test_today.py`).
- **Setup summary.** `setup` is `{"steps_left": n}`: how many setup steps are not done. It is `null` once the user dismissed "Finish setup" or no step is left (see "Setup").

## On the phone

`TodayView` has no title on screen: the navigation bar is hidden, and "Today" stays only for the back button and VoiceOver. The greeting is its header (`Greeting`, `GreetingRow`, the `pageTitle` and `lede` styles): the part of the day in New York (early morning 4–7 "Early start", morning "Good morning", afternoon, evening, late night 22–4 "Hello, night owl"), shown at once, then one short line in New York that fades in, both in the label color (grey would fall to about 2:1 on the field's top) and wrapping at any text size, picked on the first load of each launch and never the line the last launch showed. With a date today or nothing waiting the line is about that; otherwise it comes from that part of the day's pool of 8 lines, plus 3 for any time. The copy follows the brand voice: no exclamation marks, emoji, urgency, or claims about what autopilot did. Below it, at the same gap as below the count (about 48 pt), comes the review count (the digits pulled 5% left onto the text margin, the words in `title3` medium so the number leads): the number in the `display` style in the accent color with "replies wait for you" and the hot-lead line beside it on one baseline (stacked when they don't fit, at large text sizes), over a `MeshGradient` color field that runs under the status bar and scrolls away with the content. The field is full at 3 or more waiting items, softer at 1 or 2, and gone at 0. The count rolls (`contentTransition(.numericText())`). Once per launch (once the splash has gone; never on a tab switch or a resume, `CountUp.rolled` lives as long as the process), the count rolls up from 0 a step every 85 ms, every number up to 12 and then 12 even steps (`CountUp.steps(to:)`), with a soft tap (`.count`) on each step; meanwhile the field below its top row (where the greeting sits) swells and its middle drifts for 1.8 s, then settles. Coming back to Today shows the field at rest, and a reload that changes the count plays no haptic. VoiceOver reads the real count throughout. With Reduce Motion or Low Power Mode on (`motionReduced`), the count shows at once and fades, the field is hidden, and nothing plays. Tapping the count opens Review.

Under the count, "Finish setup" has a progress ring (the accent arc for the share of the 5 setup steps done, "2/5" inside, filling on appear) and says how many setup steps are left while `setup` is not null; it opens setup on those steps, and its `xmark` hides it, with Undo in a toast (see "Setup"). Below it come the three groups, each with a count in its header; Overdue's header is in the accent color. A row is the card's face, the name ("Date with Ada" for a date), what to do, and the time: the date's time, the due day ("2 days late" in the accent color), how long a Stalled chat has been quiet, or the day of the date to rate. A row opens its card; a date to rate opens the rating sheet. With all three groups empty, Today says "Nothing for today" in New York. Pull to refresh; the screen reloads each time it appears. Each load sets the Review tab's badge to the review count.

`APIClient.today()` is `GET /today`; `APIClient.setTimeZone(_:)` is the launch call above. Today sends it once, before its first load.

## Limits

- The color field is alive while Today is on screen and near the top: it breathes on a slow 14 s cycle, swells for 1.8 s on an open and on any reload that changes the count, the hot leads or the dates today (`Pulse`), warms toward pink with hot leads (pink, not amber, in the top corner in dark mode, where amber turns brown), and takes the part of the day's mix (amber in the morning, pink in the evening, dimmer late at night). Its top row, under the greeting, never changes. It fades out over its lower half, and holds still off screen, scrolled away, or with Reduce Motion or Low Power Mode (where it is hidden).
- Seen on screen in light, dark, at the largest accessibility size and empty (`docs/design/screenshots/redesign/t54-*`). Not seen: the count rolling up on open, the field drifting, Reduce Motion, the rating sheet and opening a card from a row (no taps in the simulator checks), and VoiceOver.
