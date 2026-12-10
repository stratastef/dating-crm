# iOS app shell and shared components

The signed-in app is `MainTabView` (`ios/DatingCRM/Screens/MainTabView.swift`): a five-tab `TabView` that opens on Today (ADR 0005). Each tab owns its `NavigationStack`, except Pipeline, whose `PipelineView` keeps its own for push taps. iOS 26 is the minimum (ADR 0002). On iPhone the app is portrait only (`INFOPLIST_KEY_UISupportedInterfaceOrientations`): turning the phone with rotation lock off leaves it upright.

| Tab | Shows now |
| --- | --- |
| Today | `TodayView` (see "Today"). Tapping the review count switches to Review. |
| Review | `QueueView`: the review queue as faces in glass (see "Review queue", On the phone). The tab's badge is the review count from Today's last load. |
| Pipeline | `PipelineView`: `GET /pipeline` grouped by who acts next (see "Pipeline", On the phone). A tapped push switches to this tab and opens the card. Search (minimized to a toolbar button) filters the loaded cards by name and opens every group; the plus button opens `NewCardSheet` to add a card by hand. |
| Swipe | `SwipeView`: the Off state, the deck (Goodhour deals) or the sorted grid (Goodhour sorts), as the Swipe style says (see "Swipe copilot", On the phone) |
| You | `YouView`, inset grouped like iOS Settings. On top, the profile row: the lead photo, the dating apps the user is on as dots (`AppDot`), and how many ideas Goodhour has for the profile; it opens `YourProfileView`. Then two tiles: Autopilot's state (`YouSummary.autopilot`, opens `AutopilotView`) and this week's good dates per hour (opens `DashboardView`). Then the groups, each row an icon, a title and its current value (`SettingsLabel`): How Goodhour works for you (Autopilot, What you want `PreferencesView`, Swipe layout `SwipeLayoutSection`), Connections (Connected apps `ConnectedAppsView`, with a dot when one broke; Calendar `CalendarView`), Settings (Notifications `NotificationsView`, Privacy `PrivacyView`, Haptics), Your data (Activity log `ActivityLogView`, Find and purge `PurgeView`), Help (Replay the tour, see "Guided tour"; Replay onboarding, see "Welcome carousel"), Sign out, which asks first. If `POST /sign-out` fails, the phone stays signed in and an `InlineError` under Sign out says so, with Try again. `YourProfileView` is the user's own profile as a match sees it: the lead photo large, up to three ideas (`YouSummary.ideas`: add or rank photos, an edit on offer, the voice questions, a missing bio for an app the user is on), the photos in order, the accepted bio and prompt answers per app, and the voice questionnaire's progress, each with Edit (`PhotosView`, `BiosView`, `VoiceView`) |

## Switching tabs

`TabView` keeps each tab alive once visited, and each tab reloads on every visit (`.task` runs on each appearance), so a change made elsewhere shows. A reload is quiet: it replaces what shows in one step (You assembles every tile and row value first), and a cancelled one (the user switched tabs mid-load) changes nothing: no error row, no values wiped. A failed reload keeps what shows.

`TabCache` (`ios/DatingCRM/TabCache.swift`), owned by `MainTabView`, holds what Review (`ReviewQueue`), Pipeline, Swipe (`SwipeTab`) and You (`YouTab`) show. Once the splash has gone, `prefetch()` loads each one after another in the background, once per launch, so a tab's first visit shows its content instead of a skeleton. The skeleton is left for a tab opened before its prefetch came back.

Photos: `PhotoCache` (`Components/PhotoCache.swift`) keeps match photos by URL, decoded in memory for the launch and as files in Caches across launches (pruned after 30 days unused, emptied at sign-out). `CachedAsyncImage` (`Avatar`, the full profile's photos) and `FramedPhoto` read it on their first frame, so a photo seen before shows with no flash. Today waits for its faces under the splash; the prefetch then warms Review's faces and the first Swipe profiles (framed, faces found) and the Pipeline's and Swipe's avatars. Use `CachedAsyncImage` rather than `AsyncImage` for any new photo.

## Look (ADR 0009, `docs/design/mockups/a3-combined.html`)

`MainTabView` sets three things for every screen: `.tint(.primary)`, so buttons, links and the selected tab are black or white; `.listStyle(.plain)`; and `motionReduced` (below).

Above the tab bar, on every tab, the status strip (`StatusStrip`, see "Status strip") shows what stops autopilot, with Resume or Reconnect.

The shared components are in `ios/DatingCRM/Components/`, one file each:

| Type | File | Use |
| --- | --- | --- |
| `.accent`, `.accentSoft`, `.secondaryText` | `Palette.swift` | Colors as `ShapeStyle`s: `.foregroundStyle(.accent)`. The accent only marks what waits on the user. Use `.secondaryText` for grey text: the system `.secondary` is under 4.5:1 on white. |
| `.primaryCapsule`, `.secondaryCapsule` | `Palette.swift` | Button styles: a capsule in the label color, or on the system fill. 44 pt high. |
| `AIMarker(.draft / .autopilot / .suggests)` | `AIMarker.swift` | The sparkles symbol and its label; VoiceOver reads the spoken label. |
| `Badge(.hot / .stalled / .overdue(days:))` | `Badge.swift` | Icon plus text. Hot and Overdue are accent, Stalled grey. |
| `Toast` and `.toast($toast)` | `Toast.swift` | On Liquid Glass at the bottom for 5 seconds; Undo when `undo` is set. VoiceOver announces the text. |
| `Toast.sending(to: name) { undo }` | `Toast.swift` | The user's Send: "Sending to Ada…" with Undo and an accent ring that drains over the 5 seconds the server holds the send, then "Sent to Ada". With motion reduced the ring fades instead. `undo` calls `client.undoSend(draftID:)` (`409`: too late). Review uses it; so does the card's composer. |
| `Ring(left:)` | `Ring.swift` | Time left as a 22 pt accent ring, full at 1, gone at 0. Hidden from VoiceOver: the text beside it says what it counts down to. `Toast.sending` and `PlannedRing` draw it. |
| `PlannedRing(draft:)` | `PlannedRing.swift` | A planned send's `Ring`, draining from `Draft.createdAt` to `Draft.sendAt`, redrawn every second by `TimelineView`. With motion reduced it stays where it was drawn. `PlannedRing.left(from:to:now:)` is the share left. |
| `Held(after:) { action }` | `Held.swift` | Runs the action after 5 seconds unless `undo()` comes first; `undo()` is false once it started. Pair it with a toast's Undo for what the server cannot take back (a swipe). |
| `SwipeLayoutSection(client:)` | `SwipeLayoutSection.swift` | The Swipe layout choice as one list section that loads and saves itself. Under You and in the setup step. |
| `SettingsLabel(title:symbol:value:attention:)`, `SettingsIcon(symbol:)`, `AppDot(state:)` | `SettingsRow.swift` | A settings row's label as iOS Settings draws it: an SF Symbol on a 30 pt rounded square, the title, then the current value in grey, or an accent dot when it waits on the user. Use it as a `NavigationLink` or `Toggle` label in an inset grouped list. `AppDot` is a dating app's state: green while connected, the accent when broken. You, Autopilot and Connected apps use them. |
| `RelativeTime.since/day/due/around`, `TimeAgoText` | `RelativeTime.swift` | "10m", "4d", "Today", "Sat", "2 days late"; the year only when it is not this year. `around` is a send time: "around 20:15", "tomorrow around 07:05". |
| `Avatar(name:photo:size:)` | `Avatar.swift` | The photo (from `PhotoCache`) at 48 pt (`size` for smaller, such as 32 pt in a navigation bar), a shimmering skeleton circle while it loads, or the monogram in New York on the soft accent (no photo, or it failed). Puts the row's separator 14 pt past itself. |
| `Inset { … }` | `Inset.swift` | A solid surface inside a glass plate or the composer, where grey text and the AI marker stay at 4.5:1. |
| `DraftComposer(client:card:toast:needsVoice:reload:sent:)` | `DraftComposer.swift` | The card's draft docked at the bottom of its chat (see "Cards and messages", On the phone). |
| `SuggestedSendTime(draft:)` | `SuggestedSendTime.swift` | "Best sent around 20:15 · reason" for the user's draft while its send time is ahead; in the draft's `Inset`. Review and the composer. |
| `SendAtButton(at:action:)` | `SendAtButton.swift` | Send at: a secondary capsule "Send at 20:15" next to Send; VoiceOver reads "Send tomorrow at 07:05". |
| `HandoverBanner(client:card:handover:message:copied:changed:)` | `HandoverBanner.swift` | A card paused for handover, at the end of its chat (see "Cards and messages", On the phone). `HandoverBanner.reason(triggers)` words the trigger codes; Review uses it too. `HandoverBanner.words(_:)` is the one place a trigger code is put into words: `short` for the Pipeline's status line, `sentence` for the banner and Review. |
| `FacePhoto(name:photo:window:)` | `FacePhoto.swift` | A face that fills its frame: the photo, or a 96 pt monogram at the top of the soft accent. For Review items and the card header. `window` is the height left open above a plate. |
| `FramedPhoto(url:window:placeholder:)`, `FaceFraming` | `FaceFraming.swift` | Face-aware framing: Vision finds the largest face on the phone (cached per URL for the session) and the photo is placed so the face sits centered in the top `window` points, above a plate. When the photo cannot both cover the frame and keep the face there, it covers the width and the window and a blurred copy fills the rest, so glass still sits on the photo. With no face found it is a plain centered fill. Used by `FacePhoto` and Swipe's photos. |
| `.blurredFace()` (`BlurredFace`) | `BlurredFace.swift` | Blur photos (ADR 0009): put it on a loaded face image, inside its clip. With the setting on, the face is blurred until tapped, and that tap reveals instead of reaching the row. `Avatar`, `FacePhoto` and Swipe's photos use it; a new face (the card header) uses one of those or this. The setting is the server's (`blur_photos`); the app keeps a copy in `@AppStorage(BlurredFace.key)`, which `MainTabView` refreshes on launch and `PrivacyView` on each change. |
| `AdaptiveStack` | `AdaptiveStack.swift` | Side by side, stacked at accessibility text sizes. For row metadata and button pairs. |
| `AutonomySections(levels:choose:)` | `AutonomySections.swift` | One list section per job (Chat, Optimize profiles, Swipe) listing the four levels with `AutonomyLevel.summary`. The host loads the levels and saves the choice. Used by `AutopilotView`. |
| `.autosave(value, saved:) { save }` | `Autosave.swift` | Saves a second after the last change and when the view goes away. Pass `value` as `saved` until loaded. Ignore errors from a cancelled save. |
| `GrowingField(label:prompt:text:)` | `GrowingField.swift` | A text field that grows, hides the keyboard on return and takes taps on its whole 44 pt row. `label` is read by VoiceOver. |
| `InlineError(text:retry:)` | `InlineError.swift` | A failed load or save, right under what failed: a soft red card (red dot, the words in primary text) and a Try again capsule when `retry` is set. Without `retry` it only says what failed. Its button is borderless, so it can share a row with a field. Replaces the old `ErrorRow` and the triangle labels. Sign-in and the connect sheet use `PlainError` instead, which adds a Details tap. |
| `error.friendly`, `FriendlyError` | `FriendlyError.swift` | Every error a screen shows, in plain words: offline, the server didn't answer, signed out, gone, changed meanwhile, too many tries, the answer couldn't be read, or "Something went wrong. Try again." Never a status code or the system's text on screen. `FriendlyError.isOffline(_:)` tells the screens to leave offline to the status strip. A screen that knows what failed leads with that ("The Pipeline did not load."). |
| `EmptyState(_:message:centered:top:extra:actions:)` | `EmptyState.swift` | A screen with nothing in it yet, one way everywhere: a New York semibold title that says what will show up, a `.lede` line in grey, and the one action that fills it (a primary capsule). Review's "All caught up", Today, the Pipeline, Swipe and the Activity log use it; no `ContentUnavailableView` with a system icon. |
| `.skeleton()`, `Shimmer`, `SkeletonBar`, `SkeletonRow(kind:)`, `SkeletonRows(kind:count:)`, `SkeletonBubbles`, `SkeletonHeadline`, `SkeletonPhotoCard`, `.skeleton` | `Skeleton.swift` | Skeleton loading, in place of a spinner, on a first load only (a reload keeps what shows): grey shapes (`secondarySystemFill`, light and dark) where the content will land, so nothing jumps when it comes in. One light band sweeps across every shape on screen together; with `motionReduced` the shapes hold still. `.skeleton()` makes any shape shimmer, reads "Loading" once to VoiceOver and lets taps through. Row kinds: `.card` (a card row's shape), `.toggle`, `.text`, `.link`. Screens show a skeleton while their data is nil and there is no error; the `InlineError` replaces it. |
| `StatusStrip(client:tab:connectivity:)` | `StatusStrip.swift` | The status strip, as a modifier on the `TabView`: its bottom accessory while the phone is offline or `GET /status` has a message. Only `MainTabView` uses it. |
| `\.motionReduced` | `Motion.swift` | True with Reduce Motion or Low Power Mode on. Read it before any spring, ring or color field and use a fade instead. |
| `.tick`, `.tap`, `.press`, `.thud`, `.done`, `.alert`, `.fail`, `.count`; `Haptic`, `.haptic(_:)` and `.haptic(_:trigger:condition:)` | `Haptics.swift` | The haptics vocabulary as `SensoryFeedback` names (see "Splash and haptics"). Where one view plays several, set `haptic = Haptic(.press)` in the action and put `.haptic(haptic)` on a view that stays on screen. For one haptic on a value, `.haptic(.done, trigger: value)`. Never call `.sensoryFeedback` directly: `.haptic` is what the Haptics switch silences. |
| `HapticsSetting` | `Haptics.swift` | The Haptics switch under You (`@AppStorage("haptics")`, on by default, this phone only). |
| `HourRing.play()` | `HourRing.swift`, `HourRing.ahap` | The hour: the one Core Haptics pattern. Silent on hardware without haptics and with the Haptics switch off. |
| `Splash(ready:finish:)` | `Splash.swift` | The animated splash. Only `DatingCRMApp` uses it. |
| `Welcome(newAccount:finish:)` | `Welcome.swift` | The welcome after a sign-in. Only `DatingCRMApp` uses it. |
| `GuidedTour`, `GuidedTourCard(index:haptic:finish:)` | `GuidedTour.swift` | The guided tour's steps and its card. Only `MainTabView` hosts it (see "Guided tour"). |

## Type and spacing

`Typography.swift` holds the scale and the spacing steps. Each screen has one header and at most one hero number, and the sizes step down from there:

| Role | Font | Use |
| --- | --- | --- |
| display | `.display(size:)`: SF Pro Rounded bold, 64 pt scaled with Dynamic Type | The one hero number on a screen (Today's count) |
| pageTitle | `.pageTitle`: New York semibold, `title` | A screen's header when it has no navigation title (Today's greeting). Other screens use the navigation title |
| lede | `.lede`: New York, `body` | A warm line under the header, explanations, empty states, setup |
| section | `.headline` | Section headers, row titles |
| body | `.body` | Running text |
| meta | `.subheadline` in `.secondaryText` | Second lines, times, counts |
| caption | `.caption` | Small print, chat timestamps |

SF Pro carries the facts and New York the voice: New York only for the greeting, explanations, empty states, setup and monograms. Gaps between blocks come from `Space` (4, 8, 12, 16, 24, 32 pt), never in-between values.

## Splash and haptics

Both follow `docs/brand/motion-and-haptics.md`.

- **Splash.** `DatingCRMApp` lays `Splash` over the app on a cold launch: its state lives as long as the process, so a resume never shows it. The generated launch screen stays blank. The ring draws, the dot lands, the wordmark rises (New York stands in for Newsreader, which the app does not bundle). It fades out once the whole animation has played (the wordmark is up at 1080 ms) and the finished mark has held 600 ms, and Today's first load is over (`\.todayLoaded`), at 1.68 s at the latest. With no Today to wait for (sign-in, setup) it goes as soon as the animation has played. The clock and the animation start when the app is active, not when the view first appears, since on a cold launch iOS can still be showing the launch screen then. The fade out takes 450 ms: the splash fades itself, and `DatingCRMApp` removes it once it is invisible (an animation around the app-level state was lost, so it vanished in one frame). With motion reduced (Reduce Motion or Low Power Mode): the finished mark holds for 600 ms, then one 300 ms fade. Haptic: the hour (`HourRing`) starts 290 ms in, so its full tap lands with the dot at 740 ms; with motion reduced, one soft tap. The splash's ring is a Core Animation `strokeEnd` animation (`HourMark`'s `draw`), not a SwiftUI trim: a trim animates on the main thread, so it stuttered while Today loaded underneath. `HourRing` makes, starts and plays its haptic engine on a queue of its own, never the main thread (starting it cold froze the ring mid-draw), and the splash starts it as it appears (`HourRing.prepare()`).
- **Welcome.** Right after a sign-in (never a launch that restores the session), `DatingCRMApp` lays `Welcome` over the app for 2.6 s; a tap ends it. The mark draws at the splash's size, the dot lands at 450 ms and sends out three accent ripples, then "Welcome to Goodhour" (a new account, before setup) or "Welcome back" rises. A new account gets the hour, in step with the ring; a returning sign-in gets done. VoiceOver announces the greeting. With motion reduced: the finished mark and greeting, faded in and out; the haptic still plays. Before the welcome carousel (a new account, or Replay onboarding) it does not fade out: its mark glides (0.6 s spring) into the carousel's first-page mark, scaling to its size, while the white page and the greeting fade, and the carousel's mark shows once it lands (`WelcomeHandoff`, set in the environment as `welcomeHandoff`). With motion reduced it fades as before.
- **Haptics.** `.haptic` on the view that changes, played on the tap, not on the server's answer. Sign-in's done and fail follow the server. Done plays at the app root: sign-in is gone by then. Everything goes through the Haptics switch under You (Settings), which plays a press when turned on; the iPhone's System Haptics and Vibration switches still win. `.haptic` plays through UIKit's feedback generators (`Haptics.play`), not `sensoryFeedback`, which did not play on the owner's iPhone from the tab view and the app root.

| Moment | Haptic | Where |
| --- | --- | --- |
| Sign-in code accepted / refused | done / fail | `DatingCRMApp` / `SignInView` |
| A sign-in that created the account | hour, with the welcome | `Welcome` |
| Each step of Today's count rolling up once per launch | count (soft impact, 0.7) | `TodayView` |
| The user clears the last item in Review | done | `QueueView` (`ReviewQueue.cleared`; a load that comes back empty does not count) |
| Send, Send at, Retry, Send now, Take over, Like | press | Review items, `DraftComposer`, `HandoverBanner`, `SwipeView` |
| Copy, Dismiss, Clear, Hold, Hand back, Pass, Undo | tap | Review items, `DraftComposer`, `HandoverBanner`, `SwipeView`, the toast's Undo |
| A send fails as the user sends | fail | Review, `DraftComposer` |
| A handover fires while the card is open | alert | `CardDetailView`, not on the first load |
| A rating step, an autonomy level, a filter chip, an app chip | tick | `RatingRow`, `AutopilotView`, setup (`SetupHaptics`, see "Setup"), `PipelineChips`, `NewCardSheet` |
| Rate a date 4 or 5 | hour | the Pipeline's and Today's rating tiles, the card's Details |
| A date set: the user picks Date set, or a reload of the open card shows it | hour | `CardDetailView` |
| A pause on / off, Resume | thud / press | `AutopilotView` (the Autopilot switch and each app's), `StatusStrip` |
| Approve a paid item | thud | Review, Swipe's Super Like |
| The strip starts to say the AI budget is reached or a connector signed out | fail | `StatusStrip`, not on the first load |

Silent: a reload changing Today's count, scrolling, navigation, tab switches, the Pipeline's rows moving and anything autopilot does in the background. The Simulator plays no haptics, so each row is a manual check on an iPhone.

## Screens

A screen's own behaviour is in its feature's module doc, under "On the phone": Today, Review queue, Pipeline, Cards and messages (card detail, composer, rating sheet), Send timing, Swipe copilot, Dashboard, Autonomy and pause, Status strip, Setup, Sign-in, Sync (Connected apps), Google Calendar holds, Photos, Bios. This doc holds only what every screen shares.

## Editing screens

`VoiceView` (the voice questionnaire, rendered from the server's `questions`) and `PreferencesView` follow one pattern: load once, keep the server's copy as `saved`, `.autosave` the edited copy, and show `InlineError` under each field whose value differs from `saved` after a failed save. Lists dismiss the keyboard on scroll (`.scrollDismissesKeyboard(.immediately)`). Push either one; they set their own title and toolbar.

No screen shows scroll bars: `DatingCRMApp` sets `.scrollIndicators(.hidden)` once at the root, and every scroll view, list, sheet and pushed screen inherits it. New screens need nothing.

## Card rows

Every `Card` carries its card summary (see "Cards and messages"): `stageChangedAt`, `stalled`, `lastMessage` (`LastMessage`: sender, body, sent time), `hot`, `pendingDraft`, `leadPhotoUrl`. A row reads only these, never `/queue`. The Pipeline's row is `PipelineRow` (see "Pipeline"): two lines, the name with Hot and `TimeAgoText(date: card.lastActivity)` (the last message, or the last stage change), then the status line. Name and time are an `AdaptiveStack`, so they stack at accessibility sizes.

## API dates

`APIClient` decodes a plain day (`2026-12-01`, local midnight) or a full timestamp (`2026-11-20T10:00:00.123456Z` or with an offset). It encodes plain days only. `Message.sentAt` is the first timestamp the app reads.

## Simulator checks

Besides the Debug sign-in (`DCRM_SERVER`, `DCRM_TOKEN`) and `DCRM_TAB`, `DCRM_OPEN=voice`, `dashboard`, `autopilot`, `profile`, `preferences`, `connected-apps`, `calendar`, `swipe-layout`, `photos`, `bios`, `notifications`, `privacy`, `activity-log` or `purge` pushes that screen under You on launch: `SIMCTL_CHILD_DCRM_TAB=you SIMCTL_CHILD_DCRM_OPEN=voice xcrun simctl launch …`. `DCRM_CARD=7` with `DCRM_TAB=pipeline` opens that card on launch. `DCRM_SETUP=1` opens setup instead of the tabs, or on one step with its name (`DCRM_SETUP=voice`; see "Setup").

## Limits

- The Review badge is the system red, not the accent: `UITabBarItem.appearance().badgeColor` has no effect on the SwiftUI `TabView`. It updates when Today loads, not when Review clears an item.
- Not verified on screen: typing, autosave, the save error under a field and Edit on Voice and Preferences (screenshots only, no taps).
- Error text is still system red, under 4.5:1 on white, outside `InlineError`.

## Welcome carousel

`WelcomeCarousel` (`Components/WelcomeCarousel.swift`) opens onboarding: four full-screen pages on the brand glow (a `MeshGradient` in Today's palette), each one idea with a small drawing of the real screen: the hour mark ("Your dating life, in one calm place."), a Review draft ("Replies wait for your Send."), the Pipeline's groups ("Every match, in order."), and the autonomy levels with the Pause switch ("You set how much it does alone.", which says it can be changed any time). The last three drawings move on a loop while their page shows: Goodhour types a draft under Mia's question, it waits with a dashed edge, Send presses and it turns into a sent text; a new match lands in "Waiting for you" and Mia's row moves down to "Handled"; Profiles and Chat step up a level, then Pause turns on and everything dims. Each beat plays a light impact (`CarouselHaptics`, intensity 0.5, Pause 0.8). The glow (`CarouselGlow`) moves to the next of four poses on every page turn: its inner points drift and indigo, pink and amber trade places. Swipe or Continue moves on, Start ends it, Skip ends it early. Haptics: tap on a swiped page turn, medium impact on Continue and Skip (as in setup), press on Start. With `motionReduced` the drawings hold still with no beats, and the glow only cross-fades its colors.

- **New account:** `DatingCRMApp` shows it after the welcome and before `SetupView`, once per run of the app (`introDone`). `DCRM_SETUP` skips it.
- **Replay:** You > Help > Replay onboarding (`ReplayOnboarding`) shows the welcome, then the carousel, then setup, in a new account's order. You > Help > Replay the tour scrolls You back to the top (so the tour finds the Autopilot row) and starts only the guided tour.

## Guided tour

`MainTabView` shows the guided tour once on each phone, the first time the tabs appear after sign-in (after setup, for a new account), once whatever covers the app at launch or sign-in has closed: `DatingCRMApp` sets `\.tourHeld` while the splash shows. `GuidedTourOverlay` (`Components/GuidedTour.swift`) lays a 60% black scrim over the app with one cutout, and a bubble on clear Liquid Glass beside the cutout, with a glass pointer aimed at it (spotlight coach marks, mockup A in the project's tour-mockups). Six steps (`GuidedTour.steps`): a welcome at the bottom of the screen, then Today, Review, Pipeline, Swipe and You.

- **Tap to go on.** A step on another tab than the one showing waits for that tab: the bubble reads "Next: Review" and asks for the tap, with no Next; the tab to tap is cut out of the scrim and ringed with a pulsing accent glow, and the bubble points at it. Taps reach the app only through that tab's slot; another tab, if one is reached anyway, is switched back. The tap plays tap and opens the step. The tab's place is estimated (`GuidedTour.tabItemFrame`: five equal items 29 pt in from the sides and 21 pt up from the bottom, measured in the simulator); the tap itself goes to the real tab bar.
- **Spotlight.** Once its tab shows, the cutout moves to the step's target, which the screen marks with `.tourSpotlight(tab)`: Today's count, Review's first item (or "All caught up"), the Pipeline's first group header, Swipe's Open Autopilot button (Off) or its top card (the deck) or its grid of likes (the sorted grid), You's Autopilot row. A white outline rings it and the scrim takes every tap. The bubble sits below the target when it fits there, else above, centred on it within the screen; when it fits on neither side (a tall Review item or Swipe profile), it sits at the top of the screen without a pointer, so the target's buttons stay in view. The pointer's glass is its own: sharing a `GlassEffectContainer` with the bubble blurred the bubble's text. No target on screen: the bubble alone, at the bottom. Targets report their global frame to `TourSpotlights`, which `MainTabView` puts in the environment, and report it again each time they reappear (a tab already visited gets no new geometry change).
- **Bubble:** the title, one or two sentences in New York, step dots, Skip (all but the last step) and Next, or Done on You. Glass sits on a layer behind the content, so the black Next capsule stays black.
- **Seen:** `@AppStorage(GuidedTour.seenKey)`, on this phone only. You > Help > Replay the tour sets it false, which starts the tour again from the welcome on Today.
- **Haptics:** tap (light impact) on each step, on the awaited tab tap and on Skip; done on Done. All through `.haptic`, played by `MainTabView` so the last one survives the bubble going.
- **Motion:** the bubble and cutout spring to their new place and the text cross-fades; with `motionReduced` both fade and the glow does not pulse.
- **Scripted checks:** with `DCRM_TOKEN` set the tour starts seen, so it never covers a screenshot; add `DCRM_TOUR=1` to show it.
