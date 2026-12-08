import json

from sqlalchemy import text

from app.jobs import run_once
from app.voice import similar_chats
from tests.test_drafts import drafted, write_profile

WHATSAPP = """12/03/2025, 19:02 - Stefan: so are you a museum person or a gallery person
12/03/2025, 19:10 - Ana: museums, obviously. the dinosaurs
12/03/2025, 19:11 - Stefan: thursday at 7, natural history?
12/03/2025, 19:15 - Ana: deal! see you thursday"""


def read(name: str, *lines: tuple[str, str], app: str = "whatsapp") -> str:
    return json.dumps({"app": app, "name": name, "messages": [{"sender": s, "body": b} for s, b in lines]})


def label(outcome: str | None, evidence: str = "", persona: str = "", lesson: str = "") -> str:
    return json.dumps({"outcome": outcome, "outcome_evidence": evidence, "persona": persona, "lesson": lesson})


ANA = read(
    "Ana",
    ("me", "so are you a museum person or a gallery person"),
    ("them", "museums, obviously. the dinosaurs"),
    ("me", "thursday at 7, natural history?"),
    ("them", "deal! see you thursday"),
)


def import_ana(client, llm, outcome: str = "date", persona: str = "witty"):
    llm.replies = [ANA, label(outcome, "deal! see you thursday", persona, "a quick either-or question, then a plan")]
    return client.post("/past-chats/text", json={"text": WHATSAPP, "my_name": "Stefan"})


def run_jobs(app):
    while run_once(app.state.engine):
        pass


def test_a_pasted_chat_is_stored_as_a_past_chat_with_claudes_label(app, client, llm):
    response = import_ana(client, llm)

    assert response.status_code == 201
    chat = response.json()
    assert chat == {
        "id": chat["id"],
        "app": "whatsapp",
        "name": "Ana",
        "outcome": "date",
        "outcome_evidence": "deal! see you thursday",
        "outcome_by": "engine",
        "persona": "witty",
        "card_id": None,
        "messages": 4,
    }
    assert "The person importing appears as: Stefan" in llm.prompts[-2]
    lines = client.get(f"/past-chats/{chat['id']}").json()["lines"]
    assert lines[1] == {"sender": "them", "body": "museums, obviously. the dinosaurs"}  # kept as written


def test_a_past_chat_is_never_a_card(app, client, llm):
    import_ana(client, llm)

    assert client.get("/cards").json() == []
    assert client.get("/pipeline").status_code == 200
    with app.state.engine.begin() as db:
        assert db.execute(text("SELECT count(*) FROM messages")).scalar_one() == 0


def test_the_users_outcome_holds_against_claudes_later_guess(app, client, llm):
    chat_id = import_ana(client, llm, outcome="fizzled").json()["id"]

    chosen = client.patch(f"/past-chats/{chat_id}", json={"outcome": "number"}).json()
    assert chosen["outcome"] == "number" and chosen["outcome_by"] == "user" and chosen["outcome_evidence"] == ""

    llm.replies = [read("Ana", ("me", "still on?")), label("unmatched", "they left")]
    again = client.post(
        f"/past-chats/screenshots?past_chat_id={chat_id}", content=b"png", headers={"content-type": "image/png"}
    ).json()
    assert again["outcome"] == "number" and again["outcome_by"] == "user" and again["messages"] == 5


def test_screenshots_add_to_a_past_chat_in_order(app, client, llm):
    llm.replies = [read("Kim", ("me", "hi"), ("them", "hey"), app="hinge"), label(None)]
    first = client.post("/past-chats/screenshots", content=b"png", headers={"content-type": "image/png"}).json()
    assert first["outcome"] is None and first["outcome_by"] is None

    llm.replies = [read("Kim", ("me", "drinks friday?")), label("date", "friday works", "direct")]
    client.post(f"/past-chats/screenshots?past_chat_id={first['id']}", content=b"png", headers={"content-type": "image/png"})

    chat = client.get(f"/past-chats/{first['id']}").json()
    assert [line["body"] for line in chat["lines"]] == ["hi", "hey", "drinks friday?"]
    assert chat["app"] == "hinge" and chat["outcome"] == "date" and chat["persona"] == "direct"


def test_an_unreadable_or_empty_import_stores_nothing(client, llm):
    llm.replies = ["not json"]
    assert client.post("/past-chats/text", json={"text": "hi"}).status_code == 502
    llm.replies = [read("Ana")]
    assert client.post("/past-chats/text", json={"text": "hi"}).status_code == 422
    assert client.get("/past-chats").json() == []


def test_another_users_past_chat_cannot_be_read_changed_or_added_to(client, client_for, llm):
    chat_id = import_ana(client, llm).json()["id"]
    other = client_for("other@example.com")

    assert other.get(f"/past-chats/{chat_id}").status_code == 404
    assert other.patch(f"/past-chats/{chat_id}", json={"outcome": "fizzled"}).status_code == 404
    assert other.delete(f"/past-chats/{chat_id}").status_code == 404
    calls = len(llm.prompts)
    posted = other.post(
        f"/past-chats/screenshots?past_chat_id={chat_id}", content=b"png", headers={"content-type": "image/png"}
    )
    assert posted.status_code == 404 and len(llm.prompts) == calls  # refused before Claude is paid for
    assert other.get("/past-chats").json() == []


def test_persona_notes_are_learned_and_steer_drafts(app, client, llm):
    write_profile(app, client, llm, "Short, lowercase.")
    import_ana(client, llm)
    llm.replies = [
        read("Bo", ("me", "so what do you do for work? and what do you do for fun? and where do you live?")),
        label("fizzled", "no reply", "sincere", "three questions in one message"),
    ]
    client.post("/past-chats/text", json={"text": "..."})
    llm.reply = json.dumps(
        {"personas": {"witty": "one-line callbacks, no emoji", "pirate": "arrr matey"}, "avoid": "three questions at once"}
    )
    run_jobs(app)

    notes_prompt = next(prompt for prompt in reversed(llm.prompts) if "<lessons>" in prompt)
    assert '<lesson kind="worked" persona="witty">a quick either-or question, then a plan</lesson>' in notes_prompt
    assert '<lesson kind="fizzled" persona="sincere">three questions in one message</lesson>' in notes_prompt
    assert '<example outcome="date" persona="witty">' in notes_prompt  # whole chats only from ones that worked
    assert '<example outcome="fizzled"' not in notes_prompt
    card_id = client.post("/cards", json={"app": "tinder", "name": "Sam"}).json()["id"]
    llm.reply = drafted("hi")
    client.post(f"/cards/{card_id}/drafts")

    prompt = llm.prompts[-1]
    assert "The way this person does it: one-line callbacks, no emoji" in prompt
    assert "<what_fizzled>\nthree questions at once\n</what_fizzled>" in prompt
    persona_block = prompt.split("<persona>")[1].split("</persona>")[0]
    assert "arrr matey" not in persona_block  # not a persona


def test_the_style_profile_weighs_messages_from_chats_that_worked(app, client, llm):
    import_ana(client, llm)
    llm.reply = "profile"
    run_jobs(app)

    voice_prompt = next(prompt for prompt in reversed(llm.prompts) if "<questionnaire>" in prompt)
    worked = voice_prompt.split("<messages_that_worked>")[1]
    assert "thursday at 7, natural history?" in worked
    assert "the dinosaurs" not in worked  # only the user's own messages


def test_past_chats_that_went_well_are_drafting_examples_and_the_persona_ranks_first(app, client, llm):
    import_ana(client, llm, persona="witty")
    llm.replies = [read("Kim", ("me", "museums are fun"), ("them", "here's my number")), label("number", "", "playful")]
    client.post("/past-chats/text", json={"text": "..."})
    llm.replies = [read("Bo", ("me", "museums?")), label("fizzled")]
    client.post("/past-chats/text", json={"text": "..."})
    card_id = client.post("/cards", json={"app": "tinder", "name": "Sam"}).json()["id"]
    client.post(f"/cards/{card_id}/messages", json={"sender": "them", "body": "museums are fun"})

    with app.state.engine.begin() as db:
        user_id = db.execute(text("SELECT id FROM users")).scalar_one()
        plain = similar_chats(db, user_id, card_id)
        witty = similar_chats(db, user_id, card_id, persona="witty")

    assert [chat.persona for chat in plain][:2] == ["playful", "witty"]  # Kim's chat shares more wording
    assert "fizzled" not in {chat.persona for chat in plain} and len(plain) == 2
    assert witty[0].persona in {"witty", "playful"}


def test_deleting_all_past_chats_deletes_the_notes_learned_from_them(app, client, llm):
    import_ana(client, llm)
    llm.reply = json.dumps({"personas": {"witty": "callbacks"}, "avoid": ""})
    run_jobs(app)
    with app.state.engine.begin() as db:
        assert db.execute(text("SELECT count(*) FROM persona_notes")).scalar_one() == 1

    assert client.delete("/past-chats").status_code == 204

    assert client.get("/past-chats").json() == []
    with app.state.engine.begin() as db:
        assert db.execute(text("SELECT count(*) FROM persona_notes")).scalar_one() == 0
        assert db.execute(text("SELECT count(*) FROM past_messages")).scalar_one() == 0


def synced_card(client, name: str, app: str = "tinder") -> int:
    card_id = client.post("/cards", json={"app": app, "name": name}).json()["id"]
    client.post(f"/cards/{card_id}/messages", json={"sender": "them", "body": "you climb?"})
    client.post(f"/cards/{card_id}/messages", json={"sender": "me", "body": "badly. saturday?"})
    return card_id


def test_synced_chats_are_imported_from_their_cards_and_labelled_by_a_job(app, client, llm):
    kim = synced_card(client, "Kim")
    synced_card(client, "Lea", app="hinge")
    client.post("/cards", json={"app": "tinder", "name": "Empty"})  # no messages: nothing to learn

    imported = client.post("/past-chats/from-cards", json={"all": True, "app": "tinder"})

    assert imported.status_code == 201
    [chat] = imported.json()
    assert chat["card_id"] == kim and chat["name"] == "Kim" and chat["messages"] == 2 and chat["outcome"] is None
    llm.reply = label("date", "saturday works", "direct", "moved to a plan fast")  # every job's call
    run_jobs(app)
    labelled = client.get(f"/past-chats/{chat['id']}").json()
    assert labelled["outcome"] == "date" and labelled["persona"] == "direct"
    assert [line["body"] for line in labelled["lines"]] == ["you climb?", "badly. saturday?"]


def test_importing_a_card_again_refreshes_it_instead_of_duplicating(app, client, llm):
    kim = synced_card(client, "Kim")
    first = client.post("/past-chats/from-cards", json={"card_ids": [kim]}).json()[0]
    client.post(f"/cards/{kim}/messages", json={"sender": "them", "body": "saturday!"})

    again = client.post("/past-chats/from-cards", json={"card_ids": [kim]}).json()[0]

    assert again["id"] == first["id"] and again["messages"] == 3
    assert len(client.get("/past-chats").json()) == 1


def test_another_users_cards_cannot_be_imported(client, client_for):
    kim = synced_card(client, "Kim")
    other = client_for("other@example.com")

    assert other.post("/past-chats/from-cards", json={"card_ids": [kim]}).json() == []
    assert other.post("/past-chats/from-cards", json={}).status_code == 422


def test_purging_a_card_deletes_the_past_chat_copied_from_it(app, client, llm):
    kim = synced_card(client, "Kim")
    client.post("/past-chats/from-cards", json={"card_ids": [kim]})

    assert client.post("/people/purge", json={"card_ids": [kim], "confirm": "purge"}).status_code in {200, 204}

    assert client.get("/past-chats").json() == []
