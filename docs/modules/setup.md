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
- **Below it, the page reads like a text thread** (`GoodhourMessage`, `SentMessage`, `MessageBubble` in `SetupParts.swift`): Goodhour's message in a grey bubble labelled "Goodhour" shows iMessage's typing dots for 0.8 to 1.5 s (longer for a longer line), then the whole line at once with a soft tap (`SetupHaptics.received`). Bubbles use iMessage's metrics: 17 pt body text, 12 by 8 pt padding, 18 pt corners with a tight corner on the sender's side, 290 pt wide at most. Then the question in New York types out (`TypedText`, about 35 letters a second), and the panel rises. With motion reduced the text shows at once.
- **Continue sends the answer.** Continue stays unfilled (on the system fill) until the page has an answer, then fills in the label color (`PrimaryCapsuleStyle(filled:)`). An answer is: a "looking for" choice or own words, a confirmed past chat, a voice answer, an autonomy level (always, the defaults count), a swipe layout picked, a dating app connected or copilot-only, the calendar connected. Continue with an answer turns it into a sent text on the right in the label color (the choice's title, own words as a second text, "Here are 3 of my chats", "Answered 4 of 6", the three autonomy levels, "Connected Tinder", "Connected my calendar") while the panel sinks away; 800 ms later the page moves up and away as a thread scrolls and the next page comes up from below (Back reverses it). The sent texts sit over the panel's place, so nothing above them moves. With motion reduced they fade in instead. Without an answer, Continue moves on at once. The page scrolls when it doesn't fit (the largest text sizes), anchored at the bottom, so Continue is always reachable. Confirming a past chat's outcome shows at once and rolls back if the save fails. Each autonomy summary keeps the height of the longest one, so changing a level doesn't move the page.
- **The panel** is Liquid Glass (`.setupPanel()`) at the bottom, holding the answers, Continue (the only primary button) and Finish later (saves and opens Today). Behind it sits `SetupGlow`, Today's color field moved low so the glass has something to bend (brand kit: the one gradient, carried from setup into Today). Every tap on setup (a choice, Continue, Skip, Back) drifts its three lights to the next of four poses (`SetupGlow.poses`); none with motion reduced.
- **Every choice saves at once** (text a second after typing stops, as under You), so Back, Skip and Finish later lose nothing. Continue on autonomy stores the levels as shown, and on swipe layout stores "Swipe with Goodhour" (the deck) if nothing was picked, so keeping the defaults counts as choosing them.

**Pages.**

- *What you're looking for:* three answers (a relationship, something casual, open to both) that put a sentence at the start of the preferences' wishes, plus "Anything else, in your own words", which edits the rest of the wishes. Must-haves and dealbreakers stay under You.
- *Past chats (`docs/modules/past-chats.md`):* two tiles. **Dating app** imports every synced chat of the connected app (`POST /past-chats/from-cards {"all": true, "app"}`), or opens `ConnectAppSheet` for Tinder first when none is connected (Sign in to Tinder, see `docs/modules/tinder-connector.md`). Claude labels those in the background, so the page asks `GET /past-chats` again every 2 s for up to 20 s. **Screenshots** opens the photo picker on screenshots (up to 10, one chat, oldest first, `POST /past-chats/screenshots?past_chat_id=`); it covers iMessage, which iOS gives no app access to. "Paste text or a WhatsApp export instead" opens a sheet (`POST /past-chats/text`, with "Your name in the chat" as `my_name`). The newest chat not confirmed shows its name, the line Claude's guess rests on, and the four outcomes with the guess outlined: a tap confirms or changes it (`PATCH`, `outcome_by: user`). Confirmed chats fold into "3 chats confirmed".
- *Voice:* Goodhour's line is the same either way ("Now, how you text…"), since it types before the read ends and the read can fail; the question is "Is this you?" with guesses and "How do you text?" without. With past chats imported, the page asks `POST /voice/read-chats` once (skeleton rows while Claude reads) and lists each guess: a check (kept by default), the answer, the user's own message that shows it in New York, and Change, which opens that question's tap answers under the row. The questions without a guess, usually only "What would you never say", follow as tap answers. With no past chats, or when the read fails or finds nothing, every question is asked that way ("How do you text?"): one at a time, "Question 2 of 6", chips from the server's `choices`, and "My own words" for a typed answer. A pick-one chip is the whole answer (it replaces typed words) and moves on after 350 ms when the question had no answer; changing a pick stays put. Pick-any keeps own words and waits for Next. Guesses count only when the user leaves the page by Continue or Finish later (`SetupModel.keepGuesses()`): kept ones become answers, unticked ones none; Skip keeps nothing. Tap answers save as they are picked. Continue sends "That's me", or "Mostly. Fixed 2" when guesses were unticked or changed; without guesses, "Answered 4 of 6", counting only questions answered on this page, or "Kept my answers" when none were (a replay starts with every question answered). Switching questions removes the old one at once and fades the new one in. Chips wider than the panel at large text sizes wrap their text (`FlowLayout`). The panel scrolls inside itself (360 pt) only when the list does not fit.
- *Autonomy:* per job (Chat, Optimize profiles, Swipe) a 44 pt segmented control (Off, Copilot, Autopilot, Full) with the level's summary under it, and "You can change these any time under You."
- *Swipe layout:* the two Swipe styles as tiles side by side, always the same size (`EqualTiles`), none picked until the user picks, each with a small looping drawing of its screen (`Components/SwipeLayoutPreview.swift`, which owns this step's tiles): for the deck, pile counters over a card stamped with Goodhour's call (LIKE or PASS) that leans that way and flies off; for the sorted grid, ticked faces under "Swipe through" and a send button that fills as it is held, then the faces lift away. Painted stand-ins, no photos. Motion reduced: the drawings hold still. Accessibility text sizes: plain answers instead of tiles.
- *Dating apps:* each app with its state, and Connect (`ConnectAppSheet`) where it can connect.
- *Calendar:* Connect Google Calendar (the same consent page as `CalendarView`).
- *You're set:* each server step, done or "later, from Today". Go to Today plays the hour.

**Haptics (`SetupHaptics`).** Through UIKit's generators and the Haptics switch (`haptics` in UserDefaults, on by default): a light impact at intensity 0.3 per typed letter of a question (spaces are silent), a light impact at 0.6 when Goodhour's message replaces its typing dots, a selection tick per choice (answers, outcome chips, segments, tiles, Back), and a medium impact on Continue, Skip, Finish later and Add. Go to Today also plays the hour.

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
