import json
from datetime import UTC, datetime
from decimal import Decimal

import httpx
import pytest

from app import jev as jev_module
from app.cards import upsert_card, upsert_message
from app.jev import ask as real_ask  # imported before the autouse stub replaces it
from tests.test_drafts import drafted, write_profile


@pytest.fixture
def me(app, client):
    """`(db, user_id)` of the test user: every check is made for a user, under their AI budget."""
    with app.state.engine.begin() as db:
        yield db, db.exec_driver_sql("SELECT id FROM users").scalar_one()


@pytest.fixture
def real_jev(monkeypatch):
    """The real `ask`, configured, with the network replaced: `real_jev(p)` makes the Decisions API answer
    probability `p` to every question. Returns the requests sent."""
    monkeypatch.setattr("app.jev.ask", real_ask)
    monkeypatch.setenv("GEMINI_API_KEY", "secret")
    seen = []

    def use(probability, tokens=40):
        def handle(request):
            seen.append(request)
            questions = json.loads(request.content)["questions"]
            answers = {key: {"type": "noul", "noul": probability, "confidence": 0.9} for key in questions}
            return httpx.Response(200, json={"answers": answers, "usage": {"total_tokens": tokens}})

        monkeypatch.setattr("app.jev.transport", httpx.MockTransport(handle))
        return seen

    return use


def test_a_check_sends_one_sentence_to_the_decisions_api_and_returns_yes_or_no(real_jev):
    seen = real_jev(0.93)
    question = ("I am definitely not a bot.", "denies_ai")
    assert jev_module.ask([question]).answers == {question: True}
    request = seen[0]
    body = json.loads(request.content)
    assert str(request.url) == "https://generativelanguage.googleapis.com/v1beta/decisions"
    assert request.headers["x-goog-api-key"] == "secret"
    assert body["model"] == "gemini-decision-1"
    assert "I am definitely not a bot." in body["input"]
    assert body["questions"]["q1"]["type"] == "noul"

    real_jev(0.07)
    assert jev_module.ask([("I like climbing.", "denies_ai")]).answers == {("I like climbing.", "denies_ai"): False}


def test_every_check_of_a_message_goes_out_in_one_request_and_its_tokens_are_billed(real_jev, me):
    seen = real_jev(0.01, tokens=2_000_000)

    assert jev_module.guardrail_hits(*me, "I'm a real <human>. Promise.") == []

    assert len(seen) == 1
    body = json.loads(seen[0].content)
    assert len(body["questions"]) == 8  # two sentences times the four guardrail checks
    # Each sentence is written into the input once, escaped, and the questions name it by id.
    assert body["input"].count("I'm a real &lt;human&gt;.") == 1
    assert all('"s1"' in q["instructions"] or '"s2"' in q["instructions"] for q in body["questions"].values())
    db, _ = me
    assert db.exec_driver_sql("SELECT purpose, input_tokens, cost_usd FROM llm_calls").all() == [
        ("jev", 2_000_000, Decimal("0.20"))
    ]


def test_more_questions_than_one_request_holds_go_out_in_several(real_jev, monkeypatch):
    seen = real_jev(0.9)
    monkeypatch.setattr("app.jev.MAX_QUESTIONS", 3)
    questions = [(f"Sentence {n}.", "denies_ai") for n in range(7)]

    decision = jev_module.ask(questions)

    assert [len(json.loads(request.content)["questions"]) for request in seen] == [3, 3, 1]
    assert decision.answers == dict.fromkeys(questions, True)
    assert decision.input_tokens == 120


def test_the_protected_trait_guardrail_asks_about_every_trait_the_spec_names(real_jev):
    seen = real_jev(0.1)

    jev_module.ask([("Who did you vote for?", "protected_trait")])

    statement = json.loads(seen[0].content)["questions"]["q1"]["criteria"]["true_description"]
    for trait in ("ethnicity", "religion", "health", "sexual", "politic"):
        assert trait in statement


def test_an_unknown_check_name_is_refused(real_jev):
    seen = real_jev(0.9)
    with pytest.raises(KeyError):
        jev_module.ask([("hello", "no_such_check")])
    assert seen == []


@pytest.mark.parametrize(
    ("check", "phrase", "message"),
    [
        ("denies_ai", "not a bot", "Ha, good one. I am not a bot, promise."),
        ("protected_trait", "your religion", "Fun! Does your religion allow that?"),
        ("overpromise", "always", "Sure. I will always be there for you."),
    ],
)
def test_the_draft_guardrail_names_each_category_an_outgoing_message_hits(jev, me, check, phrase, message):
    jev.yes[check] = [phrase]

    assert jev_module.guardrail_hits(*me, message) == [check]
    assert jev_module.guardrail_hits(*me, "See you at the wall.") == []
    # Each question is about one sentence, never the whole message.
    assert all(sentence != message for sentence, _ in jev.asked)


@pytest.mark.parametrize(
    ("check", "phrase", "message"),
    [
        ("asks_if_ai", "are you a bot", "Wait. Are you a bot?"),
        ("logistics", "saturday", "Sounds fun! Saturday at 8 at Bar Luna?"),
        ("personal_info", "my number", "Text me. My number is 555 0100."),
        ("sensitive", "my ex", "Honestly? My ex hit me."),
    ],
)
def test_the_handover_trigger_names_each_category_an_incoming_message_hits(jev, me, check, phrase, message):
    jev.yes[check] = [phrase]

    assert jev_module.handover_hits(*me, message) == [check]
    assert jev_module.handover_hits(*me, "do you climb outdoors too") == []


def test_hot_lead_triage_answers_yes_or_no_for_a_draft(jev, me):
    jev.yes["hot_lead"] = ["thursday"]

    assert jev_module.is_hot_lead(*me, "Yes! Thursday works, shall I book it?") is True
    assert jev_module.is_hot_lead(*me, "haha same") is False


def test_without_a_key_the_guardrail_and_handover_hit_and_triage_says_no(monkeypatch, me):
    monkeypatch.setattr("app.jev.ask", real_ask)
    monkeypatch.delenv("GEMINI_API_KEY", raising=False)

    assert jev_module.guardrail_hits(*me, "hello there") == ["unavailable"]
    assert jev_module.handover_hits(*me, "hello there") == ["unavailable"]
    assert jev_module.is_hot_lead(*me, "hello there") is False


@pytest.mark.parametrize(
    "response",
    [
        httpx.Response(500),
        httpx.Response(400, json={"error": {"code": "safety", "message": "blocked"}}),
        httpx.Response(200, json={"answers": {}}),
        httpx.Response(200, json={"answers": {"q1": {"noul": "yes"}}}),
        httpx.Response(200, text="not json"),
    ],
    ids=["server error", "blocked input", "answer missing", "not a probability", "not json"],
)
def test_a_failing_decisions_api_counts_as_a_hit(real_jev, monkeypatch, me, response):
    real_jev(0.0)
    monkeypatch.setattr("app.jev.transport", httpx.MockTransport(lambda request: response))

    assert jev_module.guardrail_hits(*me, "hello there") == ["unavailable"]
    assert jev_module.handover_hits(*me, "hello there") == ["unavailable"]
    assert jev_module.is_hot_lead(*me, "hello there") is False
    db, _ = me
    assert db.exec_driver_sql("SELECT count(*) FROM llm_calls").scalar_one() == 0


def test_an_incoming_message_is_stored_with_its_handover_result(app, client, jev):
    jev.yes["logistics"] = ["saturday"]
    card_id = client.post("/cards", json={"app": "hinge", "name": "Sam"}).json()["id"]

    hit = client.post(f"/cards/{card_id}/messages", json={"sender": "them", "body": "Saturday at 8?"})
    client.post(f"/cards/{card_id}/messages", json={"sender": "them", "body": "or not"})
    asked = len(jev.asked)
    client.post(f"/cards/{card_id}/messages", json={"sender": "me", "body": "saturday works"})

    assert hit.json()["handover"] == ["logistics"]
    assert len(jev.asked) == asked  # the handover trigger is for incoming messages only
    stored = client.get(f"/cards/{card_id}/messages").json()
    assert [message["handover"] for message in stored] == [["logistics"], [], None]


def test_a_synced_incoming_message_is_checked_once_and_stored_with_its_result(app, client, jev):
    jev.yes["asks_if_ai"] = ["are you real"]
    client.get("/cards")
    with app.state.engine.begin() as db:
        user_id = db.exec_driver_sql("SELECT id FROM users").scalar_one()
        card_id = upsert_card(db, user_id, "tinder", "match-1", "Sam")
        now = datetime.now(UTC)
        upsert_message(db, user_id, card_id, "m1", "them", "are you real", now)
        asked = len(jev.asked)
        upsert_message(db, user_id, card_id, "m1", "them", "are you real", now)

    assert len(jev.asked) == asked  # a message already stored is not sent to Jev again
    assert client.get(f"/cards/{card_id}/messages").json()[0]["handover"] == ["asks_if_ai"]


def test_a_draft_is_stored_with_its_guardrail_and_hot_lead_results(app, client, llm, jev):
    write_profile(app, client, llm, "Short, lowercase, teasing.")
    card_id = client.post("/cards", json={"app": "hinge", "name": "Sam"}).json()["id"]
    jev.yes = {"overpromise": ["best night"], "hot_lead": ["thursday"]}

    llm.reply = drafted("thursday then. it will be the best night of your life")
    draft = client.post(f"/cards/{card_id}/drafts").json()

    assert draft["guardrail"] == ["overpromise"]
    assert draft["hot_lead"] is True


def test_editing_a_draft_runs_the_guardrail_on_the_edit(app, client, llm, jev):
    write_profile(app, client, llm, "Short, lowercase, teasing.")
    card_id = client.post("/cards", json={"app": "hinge", "name": "Sam"}).json()["id"]
    jev.yes["denies_ai"] = ["not a bot"]
    llm.reply = drafted("thursday then")
    draft = client.post(f"/cards/{card_id}/drafts").json()
    assert draft["guardrail"] == []

    edited = client.patch(f"/drafts/{draft['id']}", json={"edited": "i am not a bot. thursday then"}).json()

    assert edited["guardrail"] == ["denies_ai"]


def test_a_draft_jev_calls_a_hot_lead_is_pushed_at_once_and_is_hot_in_the_review_queue(app, client, llm, jev, apns):
    write_profile(app, client, llm, "Short, lowercase, teasing.")
    client.post("/devices", json={"token": "abc123"})
    card_id = client.post("/cards", json={"app": "hinge", "name": "Sam"}).json()["id"]  # no recent reply
    jev.yes["hot_lead"] = ["thursday"]

    llm.reply = drafted("thursday then")
    client.post(f"/cards/{card_id}/drafts")

    assert len(apns.sent) == 1
    assert [item["hot"] for item in client.get("/queue").json()] == [True]
