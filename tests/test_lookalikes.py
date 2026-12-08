import json

from sqlalchemy import text

from app import lookalikes
from app.lookalikes import digest, hint_lines, nearest
from tests.test_drafts import drafted, write_profile
from tests.test_moments import user_id
from tests.test_past_chats import run_jobs
from tests.test_reads import inference, read

OUTDOORSY = {"bio": "Climbing, trail running, camping most weekends", "facts": ["Dog person"], "prompts": []}
NIGHTLIFE = {"bio": "Cocktail bars, techno, late nights downtown", "facts": [], "prompts": []}


def matched(app, client, name: str, profile: dict, stage: str = "chatting", persona: str | None = None) -> int:
    card_id = client.post("/cards", json={"app": "tinder", "name": name, "stage": stage}).json()["id"]
    with app.state.engine.begin() as db:
        db.execute(
            text("UPDATE cards SET profile = CAST(:profile AS jsonb) WHERE id = :id"),
            {"profile": json.dumps(profile), "id": card_id},
        )
        uid = db.execute(text("SELECT id FROM users")).scalar_one()
        if persona:
            db.execute(
                text(
                    "INSERT INTO card_personas (user_id, card_id, persona, chosen_by) VALUES (:u, :c, :p, 'engine')"
                ),
                {"u": uid, "c": card_id, "p": persona},
            )
        lookalikes.queue_vibe(db, uid, card_id)
    return card_id


def test_a_vibe_is_the_profile_and_the_reads_lifestyle_lines_never_a_protected_trait(app, client, llm):
    card_id = matched(app, client, "Ana", OUTDOORSY)
    client.put("/settings/protected-trait-guesses", json={"enabled": True})
    read(
        client,
        llm,
        card_id,
        [
            inference("photos", "outdoors, candid shots with friends"),
            inference("religion", "a guess", protected_trait="religion"),
            inference("tone", "playful"),
        ],
    )

    with app.state.engine.begin() as db:
        text_ = digest(db, user_id(app), card_id)

    assert "bio: Climbing, trail running, camping most weekends" in text_
    assert "photos: outdoors, candid shots with friends" in text_
    assert "a guess" not in text_  # a protected trait, even opted in
    assert "playful" not in text_  # tone is advice, not the match


def test_the_read_drops_an_inference_that_names_an_identifiable_place(client, llm, jev):
    card_id = client.post("/cards", json={"app": "tinder", "name": "Ana"}).json()["id"]
    jev.yes["names_place"] = ["blue door cafe"]

    stored = read(
        client,
        llm,
        card_id,
        [inference("photos", "always at the Blue Door Cafe on 5th"), inference("interests", "coffee")],
    ).json()

    assert [item["kind"] for item in stored] == ["interests"]


def test_a_synced_profile_queues_a_first_read_and_a_vibe(app, client, llm):
    from app.cards import store_profile

    card_id = client.post("/cards", json={"app": "tinder", "name": "Ana"}).json()["id"]
    with app.state.engine.begin() as db:
        store_profile(db, user_id(app), card_id, OUTDOORSY, ["https://example.com/a.jpg"])
        kinds = db.execute(text("SELECT kind FROM jobs WHERE status = 'queued' ORDER BY id")).scalars().all()

    assert "match_read" in kinds and "match_vibe" in kinds


def test_lookalikes_say_which_personas_worked_on_similar_profiles(app, client, llm, embeddings):
    embeddings.on()
    matched(app, client, "A", OUTDOORSY, stage="dated", persona="playful")
    matched(app, client, "B", {**OUTDOORSY, "facts": []}, stage="number_swapped", persona="playful")
    matched(app, client, "C", {**OUTDOORSY, "bio": OUTDOORSY["bio"] + ", tacos"}, stage="archived", persona="direct")
    matched(app, client, "D", NIGHTLIFE, stage="dated", persona="flirty")
    matched(app, client, "E", OUTDOORSY, stage="chatting", persona="sincere")  # no result yet
    write_profile(app, client, llm, "Short.")
    new = matched(app, client, "New", OUTDOORSY)
    run_jobs(app)

    with app.state.engine.begin() as db:
        found = nearest(db, user_id(app), new)

    assert {match.persona for match in found} >= {"playful", "direct"}
    assert "sincere" not in {match.persona for match in found}  # no result
    lines = hint_lines(found)
    assert lines[1] == "playful: 2 worked, 0 fizzled"
    assert "direct: 0 worked, 1 fizzled" in lines

    llm.reply = drafted("hi")
    client.post(f"/cards/{new}/drafts")
    block = llm.prompts[-1].split("<lookalikes>")[1].split("</lookalikes>")[0]
    assert "playful: 2 worked, 0 fizzled" in block


def test_too_few_lookalikes_give_no_hint(app, client, llm, embeddings):
    embeddings.on()
    matched(app, client, "A", OUTDOORSY, stage="dated", persona="playful")
    new = matched(app, client, "New", OUTDOORSY)
    run_jobs(app)

    with app.state.engine.begin() as db:
        assert hint_lines(nearest(db, user_id(app), new)) == []


def test_without_embeddings_there_are_no_lookalikes(app, client, llm):
    matched(app, client, "A", OUTDOORSY, stage="dated", persona="playful")
    new = matched(app, client, "New", OUTDOORSY)
    run_jobs(app)

    with app.state.engine.begin() as db:
        assert nearest(db, user_id(app), new) == []


def test_automatic_reads_are_capped_to_recent_chats_and_a_few_an_hour(app, client):
    from app.cards import store_profile
    from app.reads import AUTO_READS_PER_HOUR

    cards = [client.post("/cards", json={"app": "tinder", "name": f"M{i}"}).json()["id"] for i in range(12)]
    old = client.post("/cards", json={"app": "tinder", "name": "Old"}).json()["id"]
    with app.state.engine.begin() as db:
        db.execute(text("UPDATE cards SET created_at = now() - interval '30 days' WHERE id = :id"), {"id": old})
    with app.state.engine.begin() as db:
        uid = user_id(app)
        store_profile(db, uid, old, OUTDOORSY, [])
        for card_id in cards:
            store_profile(db, uid, card_id, OUTDOORSY, [])
        queued = db.execute(
            text("SELECT (payload->>'card_id')::bigint FROM jobs WHERE kind = 'match_read'")
        ).scalars().all()

    assert len(queued) == AUTO_READS_PER_HOUR
    assert old not in queued  # no recent chat, not new

    client.post(f"/cards/{old}/messages", json={"sender": "them", "body": "hey again"})
    with app.state.engine.begin() as db:
        db.execute(text("UPDATE jobs SET created_at = now() - interval '2 hours' WHERE kind = 'match_read'"))
        store_profile(db, user_id(app), old, OUTDOORSY, [])
        assert db.execute(
            text("SELECT count(*) FROM jobs WHERE kind = 'match_read' AND (payload->>'card_id')::bigint = :id"),
            {"id": old},
        ).scalar_one() == 1  # a recent message makes it worth reading
