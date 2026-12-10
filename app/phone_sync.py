"""Phone sync: the iPhone app reads Tinder itself and uploads what it read, so the server never calls Tinder.

After Tinder locked an account on 2026-12-08 (fresh "new device" web sign-ins, then bursts of reads from the
server's data-center address), Tinder moved onto the phone: tinder.com stays signed in inside the app (one
persistent web session, the phone's own network), and the app reads matches and chats from inside that page at
a person's pace, then posts Tinder's own JSON here. The server parses it with the Tinder connector's parsers and
stores it like a server sync would.

Such an app has no session token on the server, so every connector call for it is unavailable: nothing syncs,
sends or swipes from here, and drafts are copied into Tinder by the user. A pasted token or copilot-only ends
phone sync (`app.sync`).
"""

import logging

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy import Connection, text

from app.auth import CurrentUser, Db
from app.autopilot import pause
from app.connectors import is_copilot_only
from app.push import send_push
from app.sync import phone_synced, store_matches, store_messages
from app.tinder import parse_match, parse_message
from app.vault import delete_token

router = APIRouter()

log = logging.getLogger("phone_sync")

# The apps the phone can sync itself.
PHONE_SYNCED = ("tinder",)


@router.put("/connectors/{app}/on-phone", status_code=204)
def sync_on_phone(app: str, user: CurrentUser, db: Db) -> None:
    """The phone signed in to the app and syncs it from now on. Deletes any session token the server holds, so
    the server stops calling the app, and answers the app's alerts and copilot-only choice like a fresh token."""
    if app not in PHONE_SYNCED:
        raise HTTPException(status_code=404, detail="this app cannot sync on the phone")
    delete_token(db, user.id, app)
    where = {"user_id": user.id, "app": app}
    db.execute(text("DELETE FROM connector_alerts WHERE user_id = :user_id AND app = :app"), where)
    db.execute(text("DELETE FROM copilot_only_apps WHERE user_id = :user_id AND app = :app"), where)
    db.execute(
        text("INSERT INTO phone_synced_apps (user_id, app) VALUES (:user_id, :app) ON CONFLICT DO NOTHING"), where
    )
    # The first upload since this connect: the matches it holds get no autopilot opener (as for a token).
    db.execute(text("INSERT INTO first_syncs (user_id, app) VALUES (:user_id, :app) ON CONFLICT DO NOTHING"), where)


class UploadedMatch(BaseModel):
    has_messages: bool  # listed by `/v2/matches?message=1`
    match: dict  # one entry of Tinder's `data.matches`, as tinder.com received it


class MatchesUpload(BaseModel):
    matches: list[UploadedMatch] = Field(max_length=5000)


class Unread(BaseModel):
    id: str  # the match id
    them: str  # the other person's user id, sent back with the chat's messages


class MatchesUploaded(BaseModel):
    read: list[Unread]  # the chats with a newest message not stored yet: the phone reads these, and only these


@router.post("/connectors/{app}/phone-sync/matches", response_model=MatchesUploaded)
def upload_matches(app: str, upload: MatchesUpload, user: CurrentUser, db: Db) -> dict:
    """Every match the phone read, as Tinder listed them. Cards are made and updated as a server sync would, and
    the answer names the chats worth reading. `409`: the app is not synced on this account's phone (any more)."""
    _require_phone_sync(db, user.id, app)
    try:
        parsed = [(parse_match(item.match, item.has_messages), item.match["person"]["_id"]) for item in upload.matches]
    except (KeyError, TypeError, ValueError) as error:
        # Tinder changed its shape. Nothing of the upload is logged: it holds other people's profiles.
        log.warning("unexpected %s match shape from user %s: %r", app, user.id, type(error).__name__)
        raise HTTPException(status_code=422, detail=f"unexpected {app} match shape") from None
    them = {match["id"]: person for match, person in parsed}
    unread = store_matches(db, user.id, app, [match for match, _ in parsed])
    return {"read": [{"id": match["id"], "them": them[match["id"]]} for match in unread]}


class MessagesUpload(BaseModel):
    match_id: str
    them: str  # from `MatchesUploaded.read`
    messages: list[dict] = Field(max_length=20000)  # Tinder's `data.messages`, every page


@router.post("/connectors/{app}/phone-sync/messages", status_code=204)
def upload_messages(app: str, upload: MessagesUpload, user: CurrentUser, db: Db) -> None:
    """One chat's messages, as Tinder listed them. A match the user purged, or never uploaded, is ignored."""
    _require_phone_sync(db, user.id, app)
    card_id = db.execute(
        text("SELECT id FROM cards WHERE user_id = :user_id AND app = :app AND external_id = :external_id"),
        {"user_id": user.id, "app": app, "external_id": upload.match_id},
    ).scalar_one_or_none()
    if card_id is None:
        return
    try:
        messages = [parse_message(message, upload.them) for message in upload.messages]
    except (KeyError, TypeError, ValueError) as error:
        log.warning("unexpected %s message shape from user %s: %r", app, user.id, type(error).__name__)
        raise HTTPException(status_code=422, detail=f"unexpected {app} message shape") from None
    store_messages(db, user.id, card_id, messages)


class Stopped(BaseModel):
    # Tinder's HTTP status for the request that stopped the phone; none when it showed a check instead (`what`).
    status: int | None = None
    what: str = Field(max_length=60)  # what the phone was doing, or `challenge` / `signed out`


@router.post("/connectors/{app}/phone-sync/stopped", status_code=204)
def phone_sync_stopped(app: str, stopped: Stopped, user: CurrentUser, db: Db) -> None:
    """Tinder refused the phone, or asked it for a check (a captcha, a selfie, a new sign-in). As when Tinder
    refuses the server: an alert, Tinder's autopilot paused, a push. The phone stops until the user signs in
    again. A busy answer (429, 5xx) stores nothing: the phone just tries at its next run."""
    _require_phone_sync(db, user.id, app)
    if stopped.status == 401 or stopped.what == "signed out":
        reason = "auth failure"
    elif stopped.status == 403 or stopped.what == "challenge":
        reason = "ban signal"
    else:
        return
    db.execute(
        text(
            "INSERT INTO connector_alerts (user_id, app, capability, error, reason)"
            " VALUES (:user_id, :app, 'read_matches', :error, :reason)"
        ),
        {
            "user_id": user.id,
            "app": app,
            "error": f"on the phone: {stopped.what}" + (f" {stopped.status}" if stopped.status else ""),
            "reason": reason,
        },
    )
    pause(db, user.id, app, reason=reason)
    send_push(db, user.id, f"{app} autopilot paused", reason)


def _require_phone_sync(db: Connection, user_id: int, app: str) -> None:
    if app not in PHONE_SYNCED or app not in phone_synced(db, user_id):
        raise HTTPException(status_code=409, detail=f"{app} is not synced on this phone")
    if is_copilot_only(db, user_id, app):
        raise HTTPException(status_code=409, detail=f"{app} is stopped: sign in again to sync it")
