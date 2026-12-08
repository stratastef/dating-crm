# Autonomy and Pause

All in `app/autopilot.py`. Each job (`chat`, `profile`, `swipe`) has an autonomy level: `off`, `copilot`, `autopilot` or `full_autopilot` (Off, Copilot, Autopilot, Full autopilot). Any other value is refused with 422. Chat and profile default to `copilot`, swipe to `off`. A pause stops autopilot for one app or for all apps.

| Route | Does |
| --- | --- |
| `GET /autonomy` | Level per job |
| `PUT /autonomy/{job}` with `{"level": "full_autopilot"}` | Sets one level |
| `GET /autopilot/pause` | `{"all": false, "apps": ["tinder"]}` |
| `POST /autopilot/pause?app=tinder`, `POST /autopilot/resume?app=tinder` | Pauses or resumes one app. Without `app`: all apps. |

From code, with `app=None` meaning all apps:

```python
pause(db, user_id, "tinder", reason="ban signal")  # the reason is recorded on skipped jobs
resume(db, user_id, "tinder")
autopilot_allowed(db, user_id, "tinder", "chat")   # False if paused, or if chat autonomy is off or copilot
```

A pause stops only what the app would do alone. What the user does by hand still goes out while paused: a tapped or approved draft, a swipe, an approved paid item.

Resuming all apps lifts only the pause on all apps. An app paused on its own stays paused until it is resumed by name.

Mark a job handler as autopilot with the job it acts for, and put the app in the payload as `"app"`:

```python
@handler("send_reply", autopilot="chat")
def send_reply(db: Connection, user_id: int, payload: dict) -> None: ...
```

The worker runs such a job only if `autopilot_allowed()` is true at that moment. Otherwise it sets the job's status to `skipped` and writes the reason to `last_error`. Skipped jobs are not retried. Handlers that draft for copilot are not autopilot jobs: leave `autopilot` unset.

## On the phone

You > Autopilot (`ios/DatingCRM/Screens/AutopilotView.swift`) gathers what the app may do alone on one inset grouped screen: the Autopilot switch (on unless everything is paused, with `YouSummary.autopilot`'s line under it), Jobs (one row per job with its level; each opens a screen with that job's four levels from `AutonomySections(levels:only:choose:)`), Limits (Quiet hours, the night window; AI budget as "$8.20 of $30", `Budget.spentOfCap`, opening an editor whose cap saves as the user types through `.autosave`, `PUT /budget`; Swipes as "5 a run · 40 a day", opening an editor that saves valid limits as typed, `GET`/`PUT /swipes/limits`, see [Swipe autopilot](swipe-autopilot.md)), then Per app: one switch per app the user has cards on or that is paused, on while that app is not paused. It uses only the routes above; Settings keeps privacy and Find and purge.
