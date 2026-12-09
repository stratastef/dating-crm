# Setup

The steps that take a new user from sign-in to a working pipeline on the phone (ADR 0001). The server says which are done in `app/setup.py`; the app runs them in `ios/DatingCRM/Screens/SetupView.swift`.

| Route | Does |
| --- | --- |
| `GET /setup` | `[{"step", "done"}]`: the five steps in order, each done or not. |
| `PATCH /settings {"setup_dismissed": true}` | Hides "Finish setup" on Today. `false` shows it again. |

A step is done once its condition holds, and not before:

| `step` | Done when |
| --- | --- |
| `dating_apps` | A dating app is connected or the user chose copilot-only for it: any app whose state on `GET /connectors` is `connected` or `copilot_only`. Tinder is the only app with a connector, so choosing copilot-only for it counts. A broken connector does not. |
| `calendar` | Google Calendar is connected (`GET /calendar`). |
| `voice` | The voice questionnaire has at least one answer. |
| `preferences` | The user saved preferences once (version 1 or later). |
| `swipe_layout_and_autonomy` | The Swipe layout is chosen and the user set at least one autonomy level. Until then every job runs at its default, which the user never saw. |

Each step reads the route or helper that owns it (`sync.connected_apps`, `calendar.status`, `voice.read_voice`, `current_preferences`, `swipes.read_layout`), so setup and the screen under You never disagree.

**Today's setup summary.** `GET /today` has `setup`: `{"steps_left": n}`, or `null` once the user dismissed it (`users.setup_dismissed`, migration `t70_setup_dismissed`) or no step is left. `setup.summary(user, db)` computes it.

## On the phone

**When setup runs.** Right after a phone number sign-in that created the account (`Session.isNewAccount`, see "Sign-in"), `DatingCRMApp` shows `SetupView(firstRun: true)` instead of the tabs. Sign-in, setup and the tabs cross-fade (450 ms) instead of swapping in one frame. Ending setup sets `isNewAccount` back to `false`. After a relaunch it is false, so Today's Finish setup card is the way back.

**The flow (`SetupView`, `SetupModel`, `Components/SetupParts.swift`).** One page per question, in this order: what you're looking for, past chats, voice, autonomy, swipe layout, dating apps, calendar, then "You're set". `SetupPage.pages(...)` picks them: a first run shows every page; Finish setup shows only the server steps not done (autonomy and swipe layout both belong to `swipe_layout_and_autonomy`), and past chats only while the user has none. Past chats has no server step and shows only when `GET /past-chats` answers (a 404 server leaves it out).

- **Fixed at the top:** Back (from page 2), Skip (this page only; it stays under You), and the hour ring (`ProgressMark`, 58 pt) with "2 of 7" under it. The ring draws a segment per page passed (600 ms ease) and closes on the last page, where the dot lands.
- **Below it, the page slides** sideways (spring, 450 ms; a fade with motion reduced): Goodhour's line in a bubble labelled "Goodhour", then the question in New York, then the panel. The line and the question type out (`TypedText`, about 35 letters a second); the panel rises once the line has typed. With motion reduced the text shows at once.
- **The panel** is Liquid Glass (`.setupPanel()`) at the bottom, holding the answers, Continue (the only primary button) and Finish later (saves and opens Today). Behind it sits `SetupGlow`, Today's color field moved low so the glass has something to bend (brand kit: the one gradient, carried from setup into Today); none with motion reduced.
- **Every choice saves at once** (text a second after typing stops, as under You), so Back, Skip and Finish later lose nothing. Continue on autonomy stores the levels as shown, and on swipe layout stores "One at a time" if nothing was picked, so keeping the defaults counts as choosing them.

**Pages.**

- *What you're looking for:* three answers (a relationship, something casual, open to both) that put a sentence at the start of the preferences' wishes, plus "Anything else, in your own words", which edits the rest of the wishes. Must-haves and dealbreakers stay under You.
- *Past chats (`docs/modules/past-chats.md`):* two tiles. **Dating app** imports every synced chat of the connected app (`POST /past-chats/from-cards {"all": true, "app"}`), or opens `ConnectAppSheet` for Tinder first when none is connected (Sign in to Tinder, see `docs/modules/tinder-connector.md`). Claude labels those in the background, so the page asks `GET /past-chats` again every 2 s for up to 20 s. **Screenshots** opens the photo picker on screenshots (up to 10, one chat, oldest first, `POST /past-chats/screenshots?past_chat_id=`); it covers iMessage, which iOS gives no app access to. "Paste text or a WhatsApp export instead" opens a sheet (`POST /past-chats/text`, with "Your name in the chat" as `my_name`). The newest chat not confirmed shows its name, the line Claude's guess rests on, and the four outcomes with the guess outlined: a tap confirms or changes it (`PATCH`, `outcome_by: user`). Confirmed chats fold into "3 chats confirmed".
- *Voice:* the questionnaire's questions with a field each, scrolling inside the panel (300 pt at most).
- *Autonomy:* per job (Chat, Optimize profiles, Swipe) a 44 pt segmented control (Off, Copilot, Autopilot, Full) with the level's summary under it, and "You can change these any time under You."
- *Swipe layout:* the two Swipe styles as tiles side by side, always the same size (`EqualTiles`), each with a small looping drawing of its screen (`Components/SwipeLayoutPreview.swift`, which owns this step's tiles): for the deck, pile counters over a card stamped with Goodhour's call (LIKE or PASS) that leans that way and flies off; for the sorted grid, ticked faces under "Swipe through" and a send button that fills as it is held, then the faces lift away. Painted stand-ins, no photos. Motion reduced: the drawings hold still. Accessibility text sizes: plain answers instead of tiles.
- *Dating apps:* each app with its state, and Connect (`ConnectAppSheet`) where it can connect.
- *Calendar:* Connect Google Calendar (the same consent page as `CalendarView`).
- *You're set:* each server step, done or "later, from Today". Go to Today plays the hour.

**Haptics (`SetupHaptics`).** Through UIKit's generators and the Haptics switch (`haptics` in UserDefaults, on by default): a light impact at intensity 0.3 per typed letter (spaces are silent), a selection tick per choice (answers, outcome chips, segments, tiles, Back), and a medium impact on Continue, Skip, Finish later and Add. Go to Today also plays the hour.

**Finish setup on Today (`FinishSetupCard`).** Under the count, on the same glass: the ring drawn as far as setup has come, "2 steps left", the steps left as rows (the next one highlighted), and the done ones folded into one line ("3 done: …"). A row opens `SetupView` full screen on its page; Today reloads when it closes. The `xmark` (44 pt, "Hide Finish setup") calls `client.setSetupDismissed(true)` and shows a toast with Undo.

**Under You.** Every step stays reachable: Connected apps, Calendar, Voice (Your profile), What you want (Preferences), Swipe layout, and the autonomy levels under Autopilot.

**Replay onboarding.** You > Help > Replay onboarding plays the welcome, then the whole first run (`SetupView(firstRun: true)`) full screen, for an account that is already set up. Every page shows its saved answers, so going through it changes nothing unless the user changes something.

`APIClient`: `setup() -> [SetupStep]` (`step: SetupStep.Step`, `done`), `setSetupDismissed(_:)`, and for past chats `pastChats()`, `importPastChats(fromApp:)`, `importPastChat(screenshot:addingTo:)`, `importPastChat(text:myName:)`, `setOutcome(_:pastChatID:)`; `Today.setup: SetupSummary?` (`stepsLeft`). Tests: `SetupTests`, `SetupFlowTests`, `PastChatTests`.

**Simulator checks.** Debug builds open setup with `SIMCTL_CHILD_DCRM_SETUP=1`, or on one step's page with its name (`DCRM_SETUP=swipe_layout_and_autonomy`). Screenshots of the old flow: `docs/design/screenshots/redesign/t70-*`. Mockups of this one: the owner's project files, `onboarding-designs/D-hybrid-v4.png`.

## Limits

- Not compiled or tapped here (no Xcode in the cloud session): the `ios` CI job on the owner's Mac is the first build. The feel of the letter haptics needs a check on an iPhone; if 35 taps a second blur into a buzz, tick once per word instead (`TypedText`).
- Goodhour's first line waits while the splash or the welcome covers setup (`\.tourHeld`). The welcome's mark fades rather than gliding into setup's ring; a matched move between the two is left for later.
- The guided tour still runs after setup. The plan is to cut it to one tip per tab.
- Past chats from a dating app need PR 89's `/past-chats/from-cards`; until it is deployed, that tile fails with "The chat was not added".
- If storing the autonomy levels on Continue fails, setup goes on; Today then shows the step as left.
