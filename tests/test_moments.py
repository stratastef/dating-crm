import json

from sqlalchemy import text

from app import moments
from app.moments import split
from tests.test_drafts import drafted, write_profile
from tests.test_past_chats import label, read, run_jobs


def import_chat(client, llm, name: str, lines, outcome: str | None, persona: str = ""):
    llm.replies = [read(name, *lines), label(outcome, "", persona)]
    return client.post("/past-chats/text", json={"text": "..."}).json()["id"]


def user_id(app) -> int:
    with app.state.engine.begin() as db:
        return db.execute(text("SELECT id FROM users")).scalar_one()


def test_a_chat_is_cut_into_moments_of_what_they_said_and_how_the_user_replied():
    lines = [
        ("me", "hey"),
        ("them", "hi!"),
        ("them", "how was your weekend"),
        ("me", "climbed a lot"),
        ("me", "you?"),
        ("them", "museums"),
    ]

    assert split(lines) == [
        ("", "hey"),  # an opener has no context
        ("me: hey\nthem: hi!\nthem: how was your weekend", "climbed a lot\nyou?"),
    ]


def test_moments_are_embedded_in_batches_and_kept_when_unchanged(app, client, llm, embeddings):
    embeddings.on()
    chat_id = import_chat(client, llm, "Ana", [("them", "museum or gallery?"), ("me", "museum, dinosaurs")], "date")
    run_jobs(app)
    assert embeddings.texts == ["them: museum or gallery?"]

    llm.replies = [read("Ana", ("them", "thursday?"), ("me", "deal")), label("date")]
    client.post(f"/past-chats/screenshots?past_chat_id={chat_id}", content=b"png", headers={"content-type": "image/png"})
    run_jobs(app)

    assert embeddings.texts[1:] == ["them: museum or gallery?\nme: museum, dinosaurs\nthem: thursday?"]  # only the new one
    with app.state.engine.begin() as db:
        assert db.execute(text("SELECT count(*) FROM moments WHERE embedding IS NOT NULL")).scalar_one() == 2


def test_without_embeddings_moments_wait_and_drafts_use_whole_chats(app, client, llm, embeddings):
    write_profile(app, client, llm, "Short.")
    import_chat(client, llm, "Ana", [("them", "museum or gallery?"), ("me", "museum, dinosaurs")], "date")
    run_jobs(app)
    card_id = client.post("/cards", json={"app": "tinder", "name": "Sam"}).json()["id"]
    client.post(f"/cards/{card_id}/messages", json={"sender": "them", "body": "museum or gallery?"})

    llm.reply = drafted("museum")
    client.post(f"/cards/{card_id}/drafts")

    assert embeddings.texts == []
    assert "<example_chats>" in llm.prompts[-1] and "museum, dinosaurs" in llm.prompts[-1]
    with app.state.engine.begin() as db:
        assert db.execute(text("SELECT count(*) FROM moments WHERE embedding IS NULL")).scalar_one() == 1


def test_drafts_get_the_most_similar_moments_from_chats_that_went_well(app, client, llm, embeddings):
    embeddings.on()
    write_profile(app, client, llm, "Short.")
    import_chat(client, llm, "Ana", [("them", "do you like museums or galleries"), ("me", "museums, the dinosaurs")], "date", "witty")
    import_chat(client, llm, "Kim", [("them", "do you like museums or galleries"), ("me", "galleries i guess")], "fizzled")
    import_chat(client, llm, "Lea", [("them", "what music are you into"), ("me", "jazz mostly")], "number")
    run_jobs(app)
    card_id = client.post("/cards", json={"app": "tinder", "name": "Sam"}).json()["id"]
    client.post(f"/cards/{card_id}/messages", json={"sender": "them", "body": "museums or galleries?"})

    llm.reply = drafted("museums")
    client.post(f"/cards/{card_id}/drafts")

    prompt = llm.prompts[-1]
    examples = prompt.split("<example_moments>")[1].split("</example_moments>")[0]
    assert examples.index("museums, the dinosaurs") < examples.index("jazz mostly")  # nearest first
    assert "galleries i guess" not in examples  # fizzled chats are not examples
    assert '<moment outcome="date" persona="witty">' in examples


def test_the_drafts_persona_and_a_date_rank_a_moment_higher(app, client, llm, embeddings):
    embeddings.on()
    import_chat(client, llm, "Ana", [("them", "plans this weekend"), ("me", "hiking, you?")], "number", "chill")
    import_chat(client, llm, "Bo", [("them", "plans this weekend"), ("me", "dinner with me?")], "number", "direct")
    run_jobs(app)
    card_id = client.post("/cards", json={"app": "tinder", "name": "Sam"}).json()["id"]

    with app.state.engine.begin() as db:
        found = moments.similar(db, user_id(app), card_id, "them: plans this weekend", persona="direct")

    assert [moment.persona for moment in found] == ["direct", "chill"]
    assert found[0].score > found[1].score


def test_a_live_chat_that_led_to_a_date_becomes_moments_to_learn_from(app, client, llm, embeddings):
    embeddings.on()
    dated = client.post("/cards", json={"app": "tinder", "name": "Kim", "stage": "dated"}).json()["id"]
    client.post(f"/cards/{dated}/messages", json={"sender": "them", "body": "do you climb outdoors"})
    client.post(f"/cards/{dated}/messages", json={"sender": "me", "body": "only when the rock is dry"})
    run_jobs(app)
    card_id = client.post("/cards", json={"app": "tinder", "name": "Sam"}).json()["id"]

    with app.state.engine.begin() as db:
        found = moments.similar(db, user_id(app), card_id, "them: do you climb outdoors")
        own = moments.similar(db, user_id(app), dated, "them: do you climb outdoors")

    assert [moment.reply for moment in found] == ["only when the rock is dry"]
    assert own == []  # never the card's own moments


def test_embeddings_are_paid_from_the_ai_budget_and_stop_at_the_cap(app, client, llm, embeddings):
    embeddings.on()
    import_chat(client, llm, "Ana", [("them", "museum or gallery?"), ("me", "museum")], "date")
    run_jobs(app)
    with app.state.engine.begin() as db:
        assert db.execute(text("SELECT count(*) FROM llm_calls WHERE purpose = 'embed'")).scalar_one() == 1

    import_chat(client, llm, "Bo", [("them", "hi"), ("me", "hey")], "date")
    client.put("/budget", json={"cap_usd": 0})
    before = len(embeddings.texts)
    run_jobs(app)

    assert len(embeddings.texts) == before


def test_an_unreachable_embedding_service_stores_nothing_and_breaks_nothing(app, client, llm, embeddings):
    embeddings.on()
    embeddings.fail = True
    write_profile(app, client, llm, "Short.")
    import_chat(client, llm, "Ana", [("them", "museum or gallery?"), ("me", "museum")], "date")
    run_jobs(app)
    card_id = client.post("/cards", json={"app": "tinder", "name": "Sam"}).json()["id"]

    llm.reply = drafted("hi")
    assert client.post(f"/cards/{card_id}/drafts").status_code == 201
    with app.state.engine.begin() as db:
        assert db.execute(text("SELECT count(*) FROM moments WHERE embedding IS NOT NULL")).scalar_one() == 0


def test_the_notes_job_samples_lessons_evenly_across_personas(app, client, llm):
    for index in range(14):
        llm.replies = [read(f"P{index}", ("me", "hi")), json.dumps({"outcome": "date", "persona": "witty", "lesson": f"w{index}"})]
        client.post("/past-chats/text", json={"text": "..."})
    llm.replies = [read("Q", ("me", "hi")), json.dumps({"outcome": "fizzled", "persona": "direct", "lesson": "too fast"})]
    client.post("/past-chats/text", json={"text": "..."})
    llm.reply = json.dumps({"personas": {}, "avoid": ""})
    run_jobs(app)

    prompt = next(prompt for prompt in reversed(llm.prompts) if "<lessons>" in prompt)
    assert prompt.count('kind="worked" persona="witty"') == moments_per_group()
    assert ">w13<" in prompt and ">w0<" not in prompt  # the newest
    assert '<lesson kind="fizzled" persona="direct">too fast</lesson>' in prompt


def moments_per_group() -> int:
    from app.past_chats import LESSONS_PER_GROUP

    return LESSONS_PER_GROUP
