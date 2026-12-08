"""Hinge connector, its sign-in and sync, against the hand-written fixtures in `tests/fixtures/hinge`. No live calls."""

import json
from datetime import UTC, datetime, timedelta
from pathlib import Path

import httpx
import pytest
from sqlalchemy import text

import app.hinge
from app.connectors import CapabilityFailed, CapabilityUnavailable, call, unavailable
from app.hinge import HingeConnector, parse_credentials
from app.hinge_login import SignInFailed, sign_in
from app.jobs import enqueue_recurring, run_once
from app.sync import SYNC_INTERVAL
from app.vault import read_token, store_token

FIXTURES = Path(__file__).parent / "fixtures" / "hinge"
ME = "5e1f00000000000000000001"
HINGE_TOKEN = "hinge-bearer-secret"
TOKEN = json.dumps({"token": HINGE_TOKEN, "identity_id": ME, "install_id": "install-1", "device_id": "DEVICE-1"})
SESSION_KEY = "sendbird-session-key"
ANA, BEA, CLEO = (f"sendbird_group_channel_{name}" for name in ("ana", "bea", "cleo"))


class StubHinge:
    """Stands in for prod-api.hingeaws.net and Sendbird. Set `later = True` to serve the account some days on."""

    def __init__(self):
        self.requests: list[httpx.Request] = []
        self.logins: list[tuple[str, str]] = []
        self.later = False
        self.login_frame = "LOGI" + json.dumps({"key": SESSION_KEY, "user_id": ME})

    def __call__(self, request: httpx.Request) -> httpx.Response:
        self.requests.append(request)
        host, path, query = request.url.host, request.url.path, request.url.params
        if host == "prod-api.hingeaws.net":
            if request.headers.get("Authorization") != f"Bearer {HINGE_TOKEN}":
                return self._fixture("unauthorized", 401)
            if path == "/message/authenticate" and request.method == "POST":
                return self._fixture("authenticate")
            return httpx.Response(404)
        if request.headers.get("Session-Key") != SESSION_KEY:
            return httpx.Response(400, json={"error": True, "code": 400302})
        if path == f"/v3/users/{ME}/my_group_channels":
            if self.later:
                return self._fixture("later_channels")
            return self._fixture("channels_page2" if query.get("token") == "cGFnZTI=" else "channels_page1")
        for channel in (BEA, CLEO):
            if path == f"/v3/group_channels/{channel}/messages":
                name = ("later_" if self.later else "") + "messages_" + channel.rsplit("_", 1)[1]
                if not (FIXTURES / f"{name}.json").exists():
                    return httpx.Response(400, json={"error": True, "code": 400201})
                return self._history(name, int(query["message_ts"]), int(query["next_limit"]))
        return httpx.Response(404)

    def first_frame(self, url: str, jwt: str) -> str:
        self.logins.append((url, jwt))
        return self.login_frame

    def _history(self, name: str, since: int, limit: int) -> httpx.Response:
        """Sendbird's paging: messages at or after `message_ts` (with `include=true`), oldest first, `next_limit` of them."""
        history = json.loads((FIXTURES / f"{name}.json").read_text())["messages"]
        return httpx.Response(200, json={"messages": [m for m in history if m["created_at"] >= since][:limit]})

    def _fixture(self, name: str, status: int = 200) -> httpx.Response:
        return httpx.Response(status, json=json.loads((FIXTURES / f"{name}.json").read_text()))

    def hosts(self) -> list[str]:
        return [request.url.host for request in self.requests]


@pytest.fixture
def hinge(monkeypatch):
    stub = StubHinge()
    monkeypatch.setattr(HingeConnector, "transport", httpx.MockTransport(stub))
    monkeypatch.setattr(HingeConnector, "first_frame", staticmethod(stub.first_frame))
    return stub


@pytest.fixture
def db(app, client):
    with app.state.engine.begin() as connection:
        yield connection


@pytest.fixture
def user_id(db):
    user_id = db.execute(text("SELECT id FROM users")).scalar_one()
    store_token(db, user_id, "hinge", TOKEN)
    return user_id


def test_read_matches_returns_every_open_match_on_every_page(db, user_id, hinge):
    matches = call(db, user_id, HingeConnector(), "read_matches")

    assert matches == [
        {"id": ANA, "name": "Ana", "has_messages": False, "last_message_id": None},
        {"id": BEA, "name": "Bea", "has_messages": False, "last_message_id": None},
        {"id": CLEO, "name": "Cleo", "has_messages": True, "last_message_id": "3002"},
    ]  # Dee's channel is frozen: unmatched
    assert hinge.logins == [
        (
            "wss://ws-3cdad91c-1e0d-4a0d-bbee-9671988bf9e9.sendbird.com/?user_id=5e1f00000000000000000001"
            "&ai=3CDAD91C-1E0D-4A0D-BBEE-9671988BF9E9",
            "sendbird-jwt-value",
        )
    ]
    hinge_request = hinge.requests[0]
    assert hinge_request.headers["X-Install-Id"] == "install-1"
    assert hinge_request.headers["X-Device-Id"] == "DEVICE-1"


def test_read_messages_keeps_text_tells_senders_apart_and_signs_in_to_sendbird_once(db, user_id, hinge):
    connector = HingeConnector()
    call(db, user_id, connector, "read_matches")

    messages = call(db, user_id, connector, "read_messages", CLEO)

    assert messages == [
        {"id": "3001", "sender": "them", "body": "Hi! How was your weekend?", "sent_at": "2025-11-20T18:00:00+00:00"},
        {"id": "3002", "sender": "me", "body": "Hey Cleo, good thanks. You?", "sent_at": "2025-11-20T18:05:00+00:00"},
    ]  # Hinge's "You matched" notice is not a chat line
    assert len(hinge.logins) == 1
    assert hinge.hosts().count("prod-api.hingeaws.net") == 1


def test_read_messages_pages_through_a_long_history(db, user_id, hinge, monkeypatch):
    monkeypatch.setattr(app.hinge, "MESSAGE_PAGE", 2)
    hinge.later = True

    messages = call(db, user_id, HingeConnector(), "read_messages", CLEO)

    assert [message["id"] for message in messages] == ["3001", "3002", "3004"]  # 3003 is a photo


def test_hinge_cannot_send_like_or_pass(db, user_id):
    for capability in ("send", "like", "pass", "read_candidates"):
        assert unavailable(db, user_id, HingeConnector(), capability) == f"hinge does not support {capability}"
        with pytest.raises(CapabilityUnavailable):
            call(db, user_id, HingeConnector(), capability, CLEO, "hi")


def test_an_expired_hinge_token_makes_hinge_copilot_only(db, user_id, hinge):
    store_token(db, user_id, "hinge", TOKEN.replace(HINGE_TOKEN, "expired"))

    with pytest.raises(CapabilityFailed):
        call(db, user_id, HingeConnector(), "read_matches")

    assert db.execute(text("SELECT reason FROM connector_alerts")).scalars().all() == ["auth failure"]


def test_a_refused_sendbird_login_is_transient(db, user_id, hinge):
    hinge.login_frame = "EROR" + json.dumps({"code": 400302})

    with pytest.raises(CapabilityFailed):
        call(db, user_id, HingeConnector(), "read_matches")

    assert db.execute(text("SELECT count(*) FROM connector_alerts")).scalar_one() == 0


def test_parse_credentials_names_what_is_missing_but_no_value():
    with pytest.raises(ValueError, match="missing install_id"):
        parse_credentials(json.dumps({"token": "secret-value", "identity_id": ME}))
    with pytest.raises(ValueError) as error:
        parse_credentials("secret-value")
    assert "secret-value" not in str(error.value)


# Sync: the token goes in through the API, the worker runs the job, and the result is read back through /cards.


def submit_token(client, token=TOKEN):
    return client.put("/connectors/hinge/token", json={"token": token})


def cards(client) -> dict[str, dict]:
    return {card["name"]: card for card in client.get("/cards", params={"app": "hinge"}).json()}


def messages(client, card) -> list[tuple]:
    rows = client.get(f"/cards/{card['id']}/messages").json()
    return [(row["external_id"], row["sender"], row["body"]) for row in rows]


def run_jobs(app, now=None):
    while run_once(app.state.engine, now=now):
        pass


def sync_again(app):
    later = datetime.now(UTC) + SYNC_INTERVAL + timedelta(seconds=1)
    enqueue_recurring(app.state.engine, now=later)
    run_jobs(app, now=later)


def test_a_token_that_is_not_hinge_login_output_is_refused_and_not_stored(client, app):
    response = submit_token(client, token="copied-the-wrong-thing")

    assert response.status_code == 422
    assert "copied-the-wrong-thing" not in response.text
    with app.state.engine.begin() as db:
        assert read_token(db, db.execute(text("SELECT id FROM users")).scalar_one(), "hinge") is None


def test_connected_apps_lists_hinge_as_connectable(client, hinge):
    states = {row["app"]: row["state"] for row in client.get("/connectors").json()}
    assert states["hinge"] == "not_connected"

    submit_token(client)

    states = {row["app"]: row["state"] for row in client.get("/connectors").json()}
    assert states["hinge"] == "connected"


def test_sync_brings_hinge_matches_and_messages_into_cards_without_duplicates(client, app, hinge):
    assert submit_token(client).status_code == 204
    run_jobs(app)

    synced = cards(client)
    assert {name: (card["external_id"], card["stage"]) for name, card in synced.items()} == {
        "Ana": (ANA, "matched"),
        "Bea": (BEA, "matched"),
        "Cleo": (CLEO, "chatting"),
    }
    assert messages(client, synced["Cleo"]) == [
        ("3001", "them", "Hi! How was your weekend?"),
        ("3002", "me", "Hey Cleo, good thanks. You?"),
    ]

    hinge.later = True
    sync_again(app)

    synced = cards(client)
    assert {name: card["stage"] for name, card in synced.items()} == {"Ana": "matched", "Bea": "chatting", "Cleo": "chatting"}
    assert messages(client, synced["Bea"]) == [("2001", "them", "Hello there")]
    assert messages(client, synced["Cleo"]) == [
        ("3001", "them", "Hi! How was your weekend?"),
        ("3002", "me", "Hey Cleo, good thanks. You?"),
        ("3004", "them", "All good. Coffee on Friday?"),
    ]
    sent = [request for request in hinge.requests if request.method != "GET"]
    assert {request.url.path for request in sent} == {"/message/authenticate"}  # nothing but the sign-in writes


# Sign-in: `python -m app.hinge_login`


class StubSignIn:
    def __init__(self, email_check: bool = False):
        self.email_check = email_check
        self.bodies: dict[str, dict] = {}

    def __call__(self, request: httpx.Request) -> httpx.Response:
        body = json.loads(request.content or b"{}")
        self.bodies[request.url.path] = body
        signed_in = {"identityId": ME, "token": HINGE_TOKEN, "expires": "2027-01-06T00:00:00Z"}
        match request.url.path:
            case "/identity/install" | "/auth/sms/v2/initiate":
                return httpx.Response(200 if body else 400, json={})
            case "/auth/sms/v2" if body["otp"] != "123456":
                return httpx.Response(401, json={})
            case "/auth/sms/v2" if self.email_check:
                return httpx.Response(412, json={"caseId": "case-9", "email": "s***@example.com"})
            case "/auth/sms/v2":
                return httpx.Response(201, json=signed_in)
            case "/auth/device/validate" if body == {**body, "caseId": "case-9", "code": "654321"}:
                return httpx.Response(201, json=signed_in)
        return httpx.Response(400, json={})


def test_sign_in_prints_a_token_hinge_connect_accepts():
    stub = StubSignIn()

    printed = sign_in("+15555550123", ask=lambda prompt: "123456", transport=httpx.MockTransport(stub))

    credentials = parse_credentials(printed)
    assert (credentials.token, credentials.identity_id) == (HINGE_TOKEN, ME)
    assert credentials.install_id == stub.bodies["/identity/install"]["installId"]
    assert stub.bodies["/auth/sms/v2/initiate"]["phoneNumber"] == "+15555550123"


def test_sign_in_asks_for_the_email_code_on_a_new_device():
    codes = iter(["123456", "654321"])

    printed = sign_in("+15555550123", ask=lambda prompt: next(codes), transport=httpx.MockTransport(StubSignIn(True)))

    assert parse_credentials(printed).token == HINGE_TOKEN


def test_sign_in_with_a_wrong_code_fails_without_a_token():
    with pytest.raises(SignInFailed, match="HTTP 401"):
        sign_in("+15555550123", ask=lambda prompt: "000000", transport=httpx.MockTransport(StubSignIn()))
