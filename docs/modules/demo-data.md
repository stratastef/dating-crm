# Demo data

`app/demo_seed.py` fills one account with made-up matches so every screen has something to show in a demo.

```sh
docker compose exec api python -m app.demo_seed <user_id>            # add (or replace) the demo data
docker compose exec api python -m app.demo_seed <user_id> --remove   # take it away
docker compose exec api python -m app.demo_seed <user_id> --swipes   # refill only the Swipe tab (swiping uses profiles up)
```

- **What it adds.** Ten cards across every stage, with chats, free Unsplash stock photos (a face portrait first, then a candid shot with people and an everyday scene, plus a wide one for matches; `_FACES`, `_PEOPLE`, `_SCENES`), a full profile each (bio, age, distance, job, city, facts and Hinge-style prompts, `PROFILES`), a profile video on some (public sample clips, `VIDEOS`) and match reads; a hot-lead reply, an opener with a planned send time, a copied reply, a draft with a guardrail hit and a handover with suggested replies in the review queue; twenty swipe profiles on Hinge and Bumble (fifteen to like, five to pass), each with a full profile like a match's (job, city, facts, and prompts on the Hinge ones, `CANDIDATE_PROFILES`), and a Rose to approve. Swiping on them works: neither app has a connector, so the swipe is saved and nothing reaches a dating app; activity log entries, AI spend and time in the app for the dashboard.
- **Safe to tap through.** The chats are on Hinge and Bumble, which have no connector, so their drafts offer Copy. It sets each job the account has no autonomy level for to copilot (Swipe is hidden while swipe autonomy is off), so the worker sends and swipes nothing alone.
- **Never overwrites the user's own setup.** Autonomy, swipe layout, preferences, voice and the Hinge bio are written only where empty, and `--remove` leaves them.
- **How it is removed.** Every card and swipe profile it adds has an ID starting with `demo-`; deleting a card cascades to its messages, drafts, reads, photos and audit entries. AI spend rows carry the model `demo-model`. Time-in-app rows stay.
