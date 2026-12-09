"""Tinder synced on the phone: the app uploads what tinder.com loaded, and the server never calls Tinder."""

import json
from pathlib import Path

import httpx
import pytest
from sqlalchemy import text

from app.send import refusal
from app.tinder import TinderConnector
from app.vault import read_token
from tests.test_tinder import ANA, BEA, CLEO, TOKEN, cards, messages, run_jobs

FIXTURES = Path(__file__).parent / "fixtures" / "tinder"
CLEO_PERSON = "5f00000000000000000000c3"


def tinder_json(name: str) -> dict:
    return json.loads((FIXTURES / f"{name}.json").read_text())


def listed(*names: str, has_messages: bool) -> list[dict]:
    return [
        {"has_messages": has_messages, "match": match} for name in names for match in tinder_json(name)["data"]["matches"]
    ]


def every_match(later: bool = False) -> dict:
    if later:
        return {
            "matches": listed("later_matches_new", has_messages=False)
            + listed("later_matches_messaged", has_messages=True)
        }
    return {
        "matches": listed("matches_new_page1", "matches_new_page2", has_messages=False)
        + listed("matches_messaged", has_messages=True)
    }


@pytest.fixture(autouse=True)
def no_tinder(monkeypatch):
    """Any call from the server to Tinder fails the test."""

    def refuse(request: httpx.Request) -> httpx.Response:
        raise AssertionError(f"the server called Tinder: {request.url}")

    monkeypatch.setattr(TinderConnector, "transport", httpx.MockTransport(refuse))


def on_phone(client):
    assert client.put("/connectors/tinder/on-phone").status_code == 204


def upload_cleo(client, read: list[dict]):
    [cleo] = [chat for chat in read if chat["id"] == CLEO]
    response = client.post(
        "/connectors/tinder/phone-sync/messages",
        json={"match_id": CLEO, "them": cleo["them"], "messages": tinder_json("messages_cleo")["data"]["messages"]},
    )
    assert response.status_code == 204


def tinder_state(client) -> dict:
    return next(app for app in client.get("/connectors").json() if app["app"] == "tinder")


def test_signing_in_on_the_phone_connects_tinder_without_a_token_on_the_server(client, app):
    client.put("/connectors/tinder/token", json={"token": TOKEN})

    on_phone(client)

    assert tinder_state(client) == {"app": "tinder", "state": "connected", "alert": None, "on_phone": True}
    with app.state.engine.begin() as db:
        assert read_token(db, db.execute(text("SELECT id FROM users")).scalar_one(), "tinder") is None
    run_jobs(app)  # the recurring sync finds no token, so it never calls Tinder (see `no_tinder`)


def test_uploaded_matches_become_cards_and_only_chats_with_news_are_asked_for(client, app):
    on_phone(client)

    response = client.post("/connectors/tinder/phone-sync/matches", json=every_match())

    assert response.status_code == 200
    assert response.json() == {"read": [{"id": CLEO, "them": CLEO_PERSON}]}
    assert {name: card["external_id"] for name, card in cards(client).items()} == {"Ana": ANA, "Bea": BEA, "Cleo": CLEO}

    upload_cleo(client, response.json()["read"])

    synced = cards(client)
    assert {name: card["stage"] for name, card in synced.items()} == {
        "Ana": "matched",
        "Bea": "matched",
        "Cleo": "chatting",
    }
    assert messages(client, cards(client)["Cleo"]) == [
        ("64c00000000000000000c001", "them", "Hi! How was your weekend?"),
        ("64c00000000000000000c002", "me", "Hey Cleo, good thanks. You?"),
    ]
    # Cleo's newest message is stored now, so the next upload asks for nothing.
    assert client.post("/connectors/tinder/phone-sync/matches", json=every_match()).json() == {"read": []}


def test_the_server_cannot_send_on_a_phone_synced_tinder_so_drafts_are_copied(client, app):
    on_phone(client)
    client.post("/connectors/tinder/phone-sync/matches", json=every_match())

    with app.state.engine.begin() as db:
        user_id = db.execute(text("SELECT id FROM users")).scalar_one()
        assert refusal(db, user_id, "tinder", CLEO) == "no tinder session token is stored"


def test_uploads_are_refused_unless_the_phone_syncs_tinder(client):
    assert client.post("/connectors/tinder/phone-sync/matches", json=every_match()).status_code == 409
    assert client.put("/connectors/hinge/on-phone").status_code == 404

    on_phone(client)
    client.put("/connectors/tinder/copilot-only")

    assert client.post("/connectors/tinder/phone-sync/matches", json=every_match()).status_code == 409
    assert tinder_state(client)["state"] == "copilot_only"


def test_a_pasted_token_hands_syncing_back_to_the_server(client):
    on_phone(client)

    client.put("/connectors/tinder/token", json={"token": TOKEN})

    assert tinder_state(client)["on_phone"] is False
    assert client.post("/connectors/tinder/phone-sync/matches", json=every_match()).status_code == 409


def test_a_match_tinder_lists_in_a_new_shape_is_refused_without_storing_anything(client):
    on_phone(client)

    response = client.post(
        "/connectors/tinder/phone-sync/matches", json={"matches": [{"has_messages": False, "match": {"id": "x"}}]}
    )

    assert response.status_code == 422
    assert cards(client) == {}


def test_tinder_refusing_the_phone_stops_it_until_the_user_signs_in_again(client):
    on_phone(client)

    response = client.post("/connectors/tinder/phone-sync/stopped", json={"status": 401, "what": "matches"})

    assert response.status_code == 204
    state = tinder_state(client)
    assert (state["state"], state["alert"]["reason"], state["alert"]["error"]) == (
        "broken",
        "auth failure",
        "on the phone: matches 401",
    )
    assert client.get("/autopilot/pause").json() == {"all": False, "apps": ["tinder"]}
    assert client.post("/connectors/tinder/phone-sync/matches", json=every_match()).status_code == 409

    on_phone(client)

    assert tinder_state(client)["state"] == "connected"


def test_a_check_tinder_shows_counts_as_a_ban_signal_and_a_busy_answer_as_nothing(client):
    on_phone(client)

    client.post("/connectors/tinder/phone-sync/stopped", json={"status": 429, "what": "messages"})
    assert tinder_state(client)["state"] == "connected"

    client.post("/connectors/tinder/phone-sync/stopped", json={"what": "challenge"})
    assert tinder_state(client)["alert"]["reason"] == "ban signal"


def test_each_user_uploads_only_into_their_own_cards(client_for):
    ada, bo = client_for("ada@example.com"), client_for("bo@example.com")
    on_phone(ada)
    on_phone(bo)

    ada.post("/connectors/tinder/phone-sync/matches", json=every_match())

    assert len(cards(ada)) == 3
    assert cards(bo) == {}
    # Bo has no card for Cleo, so Bo's upload of her chat is ignored.
    assert (
        bo.post(
            "/connectors/tinder/phone-sync/messages", json={"match_id": CLEO, "them": CLEO_PERSON, "messages": []}
        ).status_code
        == 204
    )
