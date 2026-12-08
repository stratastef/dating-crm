from sqlalchemy import text

from app import replay
from tests.test_drafts import drafted, write_profile
from tests.test_moments import import_chat, user_id
from tests.test_past_chats import run_jobs


def seed(app, client, llm, embeddings):
    embeddings.on()
    write_profile(app, client, llm, "Short.")
    chat = import_chat(
        client, llm, "Ana", [("them", "museums or galleries?"), ("me", "museums, the dinosaurs")], "date", "witty"
    )
    import_chat(client, llm, "Lea", [("them", "museums or galleries?"), ("me", "museums obviously")], "number", "witty")
    import_chat(client, llm, "Kim", [("them", "what music?"), ("me", "jazz")], "fizzled")
    run_jobs(app)
    return chat


def test_samples_are_replies_from_chats_that_went_well(app, client, llm, embeddings):
    seed(app, client, llm, embeddings)
    with app.state.engine.begin() as db:
        found = replay.samples(db, user_id(app), 10, seed=1)

    assert sorted(sample.reply for sample in found) == ["museums obviously", "museums, the dinosaurs"]
    assert all(sample.before == [("them", "museums or galleries?")] for sample in found)


def test_a_replay_leaves_its_own_chat_out_and_nothing_behind(app, client, llm, embeddings):
    chat = seed(app, client, llm, embeddings)
    with app.state.engine.begin() as db:
        before = db.execute(text("SELECT count(*) FROM cards")).scalar_one()
        sample = next(s for s in replay.samples(db, user_id(app), 10, seed=1) if s.past_chat_id == chat)
        llm.reply = drafted("museums for sure")
        full = replay.draft_again(db, user_id(app), sample, replay.variants(False)[replay.FULL])
        prompt = llm.prompts[-1]
        baseline = replay.draft_again(db, user_id(app), sample, replay.variants(False)[replay.BASELINE])

        assert full == baseline == "museums for sure"
        assert "museums obviously" in prompt  # the other chat that went well is an example
        assert "the dinosaurs" not in prompt  # the replayed reply is not
        assert "<persona>" in prompt and "<persona>" not in llm.prompts[-1]
        assert "<example_moments>" not in llm.prompts[-1]
        assert db.execute(text("SELECT count(*) FROM cards")).scalar_one() == before
        assert db.execute(text("SELECT count(*) FROM drafts")).scalar_one() == 0


def test_a_replay_scores_each_variant_against_the_real_reply(app, client, llm, embeddings):
    seed(app, client, llm, embeddings)
    llm.reply = drafted("museums, the dinosaurs obviously")
    with app.state.engine.begin() as db:
        results = replay.replay(db, user_id(app), count=2, ablate=True)

    assert set(results) == {"baseline", "full", "no_personas", "no_moments", "no_lookalikes"}
    assert results["full"]["drafted"] == 2 and results["full"]["failed"] == 0
    assert 0 < results["full"]["meaning"] <= 1
    assert results["full"]["beats_baseline"] == 0  # the same draft is never closer than itself
