# The user picks the Swipe style during onboarding

Swipe has two styles, and onboarding asks the user which one they want. Both start from the same thing: Goodhour's pre-screen has already called like, pass or "not sure" on every profile.

- **Goodhour deals** (stored as `one_at_a_time`): a deck. One card at a time with Goodhour's call on it; drag right to like, left to pass. The cards Goodhour is unsure about come last, with its question on the card.
- **Goodhour sorts** (stored as `list`): a grid of Goodhour's likes to untick, its passes to rescue, and its "not sure" questions, all sent together with a hold.

The owner chose this over picking one style, because swiping is more fun and checking a batch is faster, and different users want each. Both are kept and the choice can be changed later under You; do not remove one to simplify the screen. The stored values predate the two styles (2026-12-09 redesign) and were kept so older builds and stored choices stay valid.
