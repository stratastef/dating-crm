"""Tinder connector and sync, against the hand-written fixtures in `tests/fixtures/tinder`. No live calls."""

import json
import logging
from datetime import UTC, datetime, timedelta
from pathlib import Path

import httpx
import pytest
from sqlalchemy import text

from app.connectors import alerts, call
from app.jobs import enqueue_recurring, run_once
from app.sync import SYNC_INTERVAL
from app.tinder import TinderConnector
from app.vault import read_token, store_token

FIXTURES = Path(__file__).parent / "fixtures" / "tinder"
TOKEN = "tinder-session-secret"
ME = "5f0000000000000000000001"
ANA, BEA, CLEO = (ME + person for person in ("5f00000000000000000000a1", "5f00000000000000000000b2", "5f00000000000000000000c3"))
CLEO_PHOTO_1 = "https://images-ssl.gotinder.com/5f00000000000000000000c3/p-c3-1.jpg"
CLEO_PHOTO_2 = "https://images-ssl.gotinder.com/5f00000000000000000000c3/p-c3-2.jpg"


class StubTinder:
    """Stands in for api.gotinder.com. Set `later = True` to serve the state of the account some days on."""

    def __init__(self):
        self.requests: list[httpx.Request] = []
        self.later = False

    def __call__(self, request: httpx.Request) -> httpx.Response:
        self.requests.append(request)
        if request.headers.get("X-Auth-Token") != TOKEN:
            return self._fixture("unauthorized", 401)
        prefix = "later_" if self.later else ""
        path, query = request.url.path, request.url.params
        if path == "/v2/matches" and query["message"] == "0":
            if self.later:
                return self._fixture("later_matches_new")
            return self._fixture("matches_new_page2" if query.get("page_token") == "bmV4dA==" else "matches_new_page1")
        if path == "/v2/matches" and query["message"] == "1":
            return self._fixture(prefix + "matches_messaged")
        if path == f"/v2/matches/{CLEO}/messages":
            return self._fixture(prefix + "messages_cleo")
        if path == f"/v2/matches/{BEA}/messages" and self.later:
            return self._fixture("later_messages_bea")
        return httpx.Response(404, json={"meta": {"status": 404}})

    def _fixture(self, name: str, status: int = 200) -> httpx.Response:
        return httpx.Response(status, json=json.loads((FIXTURES / f"{name}.json").read_text()))

    def paths(self) -> list[str]:
        return [request.url.path for request in self.requests]


@pytest.fixture
def tinder(monkeypatch):
    stub = StubTinder()
    monkeypatch.setattr(TinderConnector, "transport", httpx.MockTransport(stub))
    return stub


@pytest.fixture
def db(app, client):
    with app.state.engine.begin() as connection:
        yield connection


@pytest.fixture
def user_id(db):
    user_id = db.execute(text("SELECT id FROM users")).scalar_one()
    store_token(db, user_id, "tinder", TOKEN)
    return user_id


def test_read_matches_returns_every_match_on_every_page(db, user_id, tinder):
    matches = call(db, user_id, TinderConnector(), "read_matches")

    assert [(m["id"], m["name"], m["has_messages"], m["last_message_id"]) for m in matches] == [
        (ANA, "Ana", False, None),
        (BEA, "Bea", False, None),
        (CLEO, "Cleo", True, "64c00000000000000000c002"),
    ]
    assert {request.headers["X-Auth-Token"] for request in tinder.requests} == {TOKEN}


def test_read_matches_reads_each_match_profile_and_photos(db, user_id, tinder):
    matches = {match["name"]: match for match in call(db, user_id, TinderConnector(), "read_matches")}

    cleo = matches["Cleo"]
    assert cleo["photos"] == [CLEO_PHOTO_1, CLEO_PHOTO_2]
    assert {key: cleo["profile"][key] for key in ("bio", "job", "school", "city")} == {
        "bio": "Bouldering, pad see ew, bad puns.",
        "job": "Product designer at Acme",
        "school": "Pratt Institute",
        "city": "Brooklyn",
    }
    assert cleo["profile"]["age"] >= 31  # born 1995: from the birth date, so it depends on today
    assert matches["Ana"]["photos"] == []
    assert (matches["Ana"]["profile"]["bio"], matches["Ana"]["profile"]["job"]) == ("", None)


def test_read_messages_tells_my_messages_from_theirs(db, user_id, tinder):
    messages = call(db, user_id, TinderConnector(), "read_messages", CLEO)

    assert messages == [
        {
            "id": "64c00000000000000000c002",
            "sender": "me",
            "body": "Hey Cleo, good thanks. You?",
            "sent_at": "2026-11-20T18:05:00.000Z",
        },
        {
            "id": "64c00000000000000000c001",
            "sender": "them",
            "body": "Hi! How was your weekend?",
            "sent_at": "2026-11-20T18:00:00.000Z",
        },
    ]


# Sync: the token goes in through the API, the worker runs the job, and the result is read back through /cards.


def submit_token(client, token=TOKEN):
    return client.put("/connectors/tinder/token", json={"token": token})


def cards(client) -> dict[str, dict]:
    return {card["name"]: card for card in client.get("/cards", params={"app": "tinder"}).json()}


def messages(client, card) -> list[tuple]:
    rows = client.get(f"/cards/{card['id']}/messages").json()
    return [(row["external_id"], row["sender"], row["body"]) for row in rows]


def run_jobs(app, now=None):
    while run_once(app.state.engine, now=now):
        pass


def sync_again(app):
    """What the worker does once the sync interval has passed."""
    later = datetime.now(UTC) + SYNC_INTERVAL + timedelta(seconds=1)
    enqueue_recurring(app.state.engine, now=later)
    run_jobs(app, now=later)


def test_the_submitted_token_is_stored_in_the_vault_and_not_echoed(client, app):
    response = submit_token(client)

    assert response.status_code == 204
    assert TOKEN not in response.text
    with app.state.engine.begin() as db:
        assert read_token(db, db.execute(text("SELECT id FROM users")).scalar_one(), "tinder") == TOKEN
        assert TOKEN not in db.execute(text("SELECT string_agg(j::text, ' ') FROM jobs j")).scalar_one()


def test_the_web_clients_headers_go_with_every_call_and_browser_headers_do_not(client, app, tinder):
    headers = {"persistent-device-id": "dev-1", "app-version": "1070500", "platform": "web", "Cookie": "c=1"}
    assert client.put("/connectors/tinder/token", json={"token": TOKEN, "headers": headers}).status_code == 204

    run_jobs(app)

    assert tinder.requests
    for request in tinder.requests:
        assert request.headers["X-Auth-Token"] == TOKEN
        assert (request.headers["persistent-device-id"], request.headers["platform"]) == ("dev-1", "web")
        assert "c=1" not in request.headers.get("cookie", "")
    assert len(cards(client)) == 3


def test_a_token_for_an_app_without_a_connector_is_refused(client):
    assert client.put("/connectors/grindr/token", json={"token": "x"}).status_code == 404


def test_first_sync_puts_new_matches_in_matched_and_matches_with_messages_in_chatting(client, app, tinder):
    submit_token(client)

    run_jobs(app)

    synced = cards(client)
    assert {name: (card["external_id"], card["stage"]) for name, card in synced.items()} == {
        "Ana": (ANA, "matched"),
        "Bea": (BEA, "matched"),
        "Cleo": (CLEO, "chatting"),
    }
    assert messages(client, synced["Cleo"]) == [
        ("64c00000000000000000c001", "them", "Hi! How was your weekend?"),
        ("64c00000000000000000c002", "me", "Hey Cleo, good thanks. You?"),
    ]
    assert messages(client, synced["Ana"]) == []


def test_a_later_sync_adds_what_is_new_without_duplicates(client, app, tinder):
    submit_token(client)
    run_jobs(app)
    tinder.later = True

    sync_again(app)

    synced = cards(client)
    assert {name: card["stage"] for name, card in synced.items()} == {
        "Ana": "matched",
        "Bea": "chatting",  # she wrote first
        "Cleo": "chatting",
    }
    assert messages(client, synced["Bea"]) == [("64b00000000000000000b001", "them", "Hello there")]
    assert messages(client, synced["Cleo"]) == [
        ("64c00000000000000000c001", "them", "Hi! How was your weekend?"),
        ("64c00000000000000000c002", "me", "Hey Cleo, good thanks. You?"),
        ("64c00000000000000000c003", "them", "All good. Coffee on Friday?"),
    ]


def test_sync_puts_the_match_profile_and_photos_on_the_card_once(client, app, tinder):
    submit_token(client)
    run_jobs(app)
    tinder.later = True
    sync_again(app)  # the same photos again: still stored once

    cleo = cards(client)["Cleo"]
    assert cleo["photos"] == [CLEO_PHOTO_1, CLEO_PHOTO_2]
    assert cleo["lead_photo_url"] == CLEO_PHOTO_1
    assert cleo["profile"]["bio"] == "Bouldering, pad see ew, bad puns."
    assert (cleo["profile"]["job"], cleo["profile"]["city"]) == ("Product designer at Acme", "Brooklyn")
    assert cleo["profile"]["prompts"] == [] and cleo["profile"]["facts"] == []
    assert cards(client)["Ana"]["photos"] == []


def test_sync_keeps_the_stage_and_notes_the_user_set(client, app, tinder):
    submit_token(client)
    run_jobs(app)
    before = cards(client)
    client.patch(f"/cards/{before['Cleo']['id']}", json={"stage": "number_swapped", "notes": "likes climbing"})
    client.patch(f"/cards/{before['Ana']['id']}", json={"stage": "archived"})
    tinder.later = True

    sync_again(app)

    after = cards(client)
    assert (after["Cleo"]["stage"], after["Cleo"]["notes"]) == ("number_swapped", "likes climbing")
    assert after["Ana"]["stage"] == "archived"


def test_messages_are_fetched_only_for_matches_with_a_new_message(client, app, tinder):
    submit_token(client)
    run_jobs(app)
    assert tinder.paths().count(f"/v2/matches/{CLEO}/messages") == 1

    sync_again(app)  # nothing changed on Tinder

    assert [path for path in tinder.paths() if path.endswith("/messages")] == [f"/v2/matches/{CLEO}/messages"]


def test_sync_runs_again_only_once_the_interval_has_passed(client, app, tinder):
    submit_token(client)
    run_jobs(app)
    requests_so_far = len(tinder.requests)

    soon = datetime.now(UTC) + SYNC_INTERVAL - timedelta(minutes=1)
    enqueue_recurring(app.state.engine, now=soon)
    run_jobs(app, now=soon)
    assert len(tinder.requests) == requests_so_far

    sync_again(app)
    assert len(tinder.requests) > requests_so_far


def test_the_recurring_sync_does_nothing_for_a_user_without_a_token(client, app, tinder):
    sync_again(app)

    assert tinder.requests == []
    assert cards(client) == {}
    with app.state.engine.begin() as db:
        assert db.execute(text("SELECT status FROM jobs WHERE kind = 'sync_matches'")).scalars().all() == ["done"]
        assert alerts(db, db.execute(text("SELECT id FROM users")).scalar_one()) == []


def test_a_synced_message_counts_like_one_added_by_hand(client, app, tinder):
    submit_token(client)
    run_jobs(app)
    with app.state.engine.begin() as db:
        # My synced message queued a rewrite of the style profile.
        assert db.execute(text("SELECT count(*) FROM jobs WHERE kind = 'voice_profile'")).scalar_one() == 1
        db.execute(text("UPDATE cards SET stalled_at = now() WHERE name = 'Cleo'"))
    assert cards(client)["Cleo"]["stalled"] is True
    tinder.later = True

    sync_again(app)  # Cleo replied

    assert cards(client)["Cleo"]["stalled"] is False


def test_each_user_gets_only_their_own_matches(client_for, app, tinder):
    alice, bob = client_for("alice@example.com"), client_for("bob@example.com")
    submit_token(alice)

    run_jobs(app)

    assert len(cards(alice)) == 3
    assert cards(bob) == {}


def test_a_purged_match_is_not_synced_back_and_what_is_kept_does_not_name_them(client, app, tinder):
    submit_token(client)
    run_jobs(app)
    cleo = cards(client)["Cleo"]

    assert client.post("/people/purge", json={"card_ids": [cleo["id"]], "confirm": "purge"}).status_code == 200
    sync_again(app)

    assert sorted(cards(client)) == ["Ana", "Bea"]
    # She cannot be added back by hand either.
    again = client.post("/cards", json={"app": "tinder", "name": "Cleo", "external_id": CLEO})
    assert again.status_code == 409
    with app.state.engine.begin() as db:
        tables = db.execute(text("SELECT tablename FROM pg_tables WHERE schemaname = 'public'")).scalars().all()
        for table in tables:
            rows = db.execute(text(f'SELECT string_agg(r::text, \' \') FROM "{table}" r')).scalar_one() or ""
            assert "cleo" not in rows.lower() and CLEO[len(ME) :] not in rows, table


def test_a_rejected_token_falls_back_to_copilot_without_leaking_the_token(client, app, tinder, caplog):
    caplog.set_level(logging.DEBUG)
    submit_token(client, "expired-session-secret")

    run_jobs(app)

    assert cards(client) == {}
    with app.state.engine.begin() as db:
        user_id = db.execute(text("SELECT id FROM users")).scalar_one()
        [alert] = alerts(db, user_id)
        stored = db.execute(text("SELECT string_agg(j::text, ' ') FROM jobs j")).scalar_one()
    assert (alert.app, alert.capability) == ("tinder", "read_matches")
    assert "401" in alert.error
    assert "expired-session-secret" not in alert.error + stored + caplog.text


def test_submitting_a_fresh_token_turns_the_connector_back_on(client, app, tinder):
    submit_token(client, "expired-session-secret")
    run_jobs(app)

    submit_token(client)
    run_jobs(app)

    assert len(cards(client)) == 3


def test_a_rejected_token_pauses_tinder_autopilot_and_alerts_with_app_and_reason(client, app, tinder):
    submit_token(client, "expired-session-secret")

    run_jobs(app)

    assert client.get("/autopilot/pause").json() == {"all": False, "apps": ["tinder"]}
    [alert] = client.get("/connectors/alerts").json()
    assert (alert["app"], alert["reason"], alert["capability"]) == ("tinder", "auth failure", "read_matches")
    assert "expired-session-secret" not in str(alert)


# Connected apps: each dating app's connector state, as the phone's Connected apps screen shows it.


def connector_states(client) -> dict[str, tuple]:
    """Each app's state, and the reason of its alert when it has one."""
    rows = client.get("/connectors").json()
    return {row["app"]: (row["state"], row["alert"] and row["alert"]["reason"]) for row in rows}


def test_each_dating_app_reports_its_connector_state(client, app, tinder):
    assert connector_states(client) == {
        "tinder": ("not_connected", None),
        "hinge": ("not_connected", None),
        "bumble": ("no_connector", None),
    }

    submit_token(client)
    assert connector_states(client)["tinder"] == ("connected", None)

    submit_token(client, "expired-session-secret")
    run_jobs(app)
    assert connector_states(client)["tinder"] == ("broken", "auth failure")

    assert client.put("/connectors/tinder/copilot-only").status_code == 204
    assert connector_states(client)["tinder"] == ("copilot_only", None)  # the user's choice answers the alert


def test_only_an_app_with_a_connector_can_be_marked_copilot_only(client):
    assert client.put("/connectors/bumble/copilot-only").status_code == 404


def test_a_pasted_token_connects_a_copilot_only_app_and_the_next_sync_runs(client, app, tinder):
    client.put("/connectors/tinder/copilot-only")

    submit_token(client)
    run_jobs(app)

    assert connector_states(client)["tinder"] == ("connected", None)
    assert len(cards(client)) == 3


def test_one_chat_tinder_refuses_is_skipped_while_the_session_still_reads_the_profile(client, app, tinder, monkeypatch):
    serve = StubTinder.__call__

    def refuse_cleo(stub, request):
        if request.url.path == f"/v2/matches/{CLEO}/messages":
            stub.requests.append(request)
            return httpx.Response(401, json={"meta": {"status": 401}})
        if request.url.path == "/v2/profile":
            stub.requests.append(request)
            return httpx.Response(200, json={"data": {}})
        return serve(stub, request)

    monkeypatch.setattr(StubTinder, "__call__", refuse_cleo)
    submit_token(client)

    run_jobs(app)

    assert set(cards(client)) == {"Ana", "Bea", "Cleo"}
    assert connector_states(client)["tinder"] == ("connected", None)


def test_a_refused_chat_ends_the_session_when_the_profile_is_refused_too(client, app, tinder, monkeypatch):
    serve = StubTinder.__call__

    def refuse_cleo(stub, request):
        if request.url.path in (f"/v2/matches/{CLEO}/messages", "/v2/profile"):
            stub.requests.append(request)
            return httpx.Response(401, json={"meta": {"status": 401}})
        return serve(stub, request)

    monkeypatch.setattr(StubTinder, "__call__", refuse_cleo)
    submit_token(client)

    run_jobs(app)

    assert connector_states(client)["tinder"] == ("broken", "auth failure")
