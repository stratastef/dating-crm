import json

from tests.test_drafts import drafted, write_profile


def card(client) -> int:
    return client.post("/cards", json={"app": "tinder", "name": "Sam"}).json()["id"]


def test_a_new_card_has_no_persona_and_lists_the_options(client):
    persona = client.get(f"/cards/{card(client)}/persona").json()

    assert persona["persona"] is None
    assert persona["chosen_by"] == "engine"
    assert {"playful", "sincere", "direct"} <= {option["name"] for option in persona["options"]}


def test_claude_picks_the_persona_with_the_first_draft(app, client, llm):
    write_profile(app, client, llm, "Short, lowercase.")
    card_id = card(client)

    llm.reply = drafted("is biscuit accepting visitors", persona="Playful", persona_reason="dog joke in bio")
    client.post(f"/cards/{card_id}/drafts")

    assert "automatic, none yet" in llm.prompts[-1]
    persona = client.get(f"/cards/{card_id}/persona").json()
    assert persona["persona"] == "playful" and persona["chosen_by"] == "engine"
    assert persona["reason"] == "dog joke in bio"


def test_while_automatic_claude_switches_the_persona(app, client, llm):
    write_profile(app, client, llm, "Short, lowercase.")
    card_id = card(client)
    llm.reply = drafted("hi", persona="playful", persona_reason="fresh match")
    client.post(f"/cards/{card_id}/drafts")

    llm.reply = drafted("that sounds hard, how are you doing", persona="sincere", persona_reason="she opened up", persona_confidence=0.9)
    client.post(f"/cards/{card_id}/drafts")

    assert "automatic, current: playful (fresh match)" in llm.prompts[-1]
    assert client.get(f"/cards/{card_id}/persona").json()["persona"] == "sincere"


def test_the_users_choice_holds_and_claude_only_suggests(app, client, llm):
    write_profile(app, client, llm, "Short, lowercase.")
    card_id = card(client)
    chosen = client.put(f"/cards/{card_id}/persona", json={"persona": "witty"}).json()
    assert chosen["persona"] == "witty" and chosen["chosen_by"] == "user"

    llm.reply = drafted("bold of you", persona="direct", persona_reason="she asked about plans", persona_confidence=0.8)
    client.post(f"/cards/{card_id}/drafts")

    assert "chosen by the person: witty. Write in it." in llm.prompts[-1]
    persona = client.get(f"/cards/{card_id}/persona").json()
    assert persona["persona"] == "witty" and persona["chosen_by"] == "user"
    assert persona["suggested"] == "direct" and persona["suggested_reason"] == "she asked about plans"

    # The next draft agrees with the user's choice: the suggestion goes.
    llm.reply = drafted("touché", persona="witty")
    client.post(f"/cards/{card_id}/drafts")
    assert client.get(f"/cards/{card_id}/persona").json()["suggested"] is None


def test_accepting_a_suggestion_is_choosing_it(client):
    card_id = card(client)
    client.put(f"/cards/{card_id}/persona", json={"persona": "witty"})

    persona = client.put(f"/cards/{card_id}/persona", json={"persona": "direct"}).json()

    assert persona["persona"] == "direct" and persona["chosen_by"] == "user" and persona["suggested"] is None


def test_handing_the_choice_back_lets_claude_switch_again(app, client, llm):
    write_profile(app, client, llm, "Short, lowercase.")
    card_id = card(client)
    client.put(f"/cards/{card_id}/persona", json={"persona": "witty"})

    back = client.put(f"/cards/{card_id}/persona", json={"persona": None}).json()
    assert back["persona"] == "witty" and back["chosen_by"] == "engine"

    llm.reply = drafted("so when are we doing this", persona="direct", persona_reason="ready to meet", persona_confidence=0.75)
    client.post(f"/cards/{card_id}/drafts")
    assert client.get(f"/cards/{card_id}/persona").json()["persona"] == "direct"


def test_an_unknown_persona_is_refused_or_ignored(app, client, llm):
    write_profile(app, client, llm, "Short, lowercase.")
    card_id = card(client)

    assert client.put(f"/cards/{card_id}/persona", json={"persona": "pirate"}).status_code == 422
    llm.reply = drafted("ahoy", persona="pirate")
    assert client.post(f"/cards/{card_id}/drafts").status_code == 201
    assert client.get(f"/cards/{card_id}/persona").json()["persona"] is None


def test_another_users_card_has_no_persona_to_read_or_set(client, client_for):
    card_id = card(client)
    other = client_for("other@example.com")

    assert other.get(f"/cards/{card_id}/persona").status_code == 404
    assert other.put(f"/cards/{card_id}/persona", json={"persona": "witty"}).status_code == 404


def test_each_draft_records_the_persona_it_was_written_in(app, client, llm):
    write_profile(app, client, llm, "Short, lowercase.")
    card_id = card(client)

    llm.reply = drafted("hi", persona="chill", persona_reason="low-key bio", persona_confidence=0.4)
    first = client.post(f"/cards/{card_id}/drafts").json()
    client.put(f"/cards/{card_id}/persona", json={"persona": "witty"})
    llm.reply = drafted("bold of you", persona="direct", persona_confidence=0.9)
    second = client.post(f"/cards/{card_id}/drafts").json()

    assert first["persona"] == "chill"  # the first pick is taken however unsure
    assert second["persona"] == "witty"  # the user's choice, not Claude's suggestion


def test_an_unsure_pick_does_not_switch_an_automatic_persona(app, client, llm):
    write_profile(app, client, llm, "Short, lowercase.")
    card_id = card(client)
    llm.reply = drafted("hi", persona="playful", persona_reason="fresh match", persona_confidence=0.9)
    client.post(f"/cards/{card_id}/drafts")

    llm.reply = drafted("ha", persona="sincere", persona_reason="maybe", persona_confidence=0.5)
    draft = client.post(f"/cards/{card_id}/drafts").json()

    assert "at least 70% sure" in llm.prompts[-1]
    assert draft["persona"] == "playful"
    assert client.get(f"/cards/{card_id}/persona").json()["persona"] == "playful"


def test_an_unsure_pick_does_not_suggest_against_the_users_choice(app, client, llm):
    write_profile(app, client, llm, "Short, lowercase.")
    card_id = card(client)
    client.put(f"/cards/{card_id}/persona", json={"persona": "witty"})

    llm.reply = drafted("touché", persona="flirty", persona_reason="maybe", persona_confidence=0.6)
    client.post(f"/cards/{card_id}/drafts")

    assert client.get(f"/cards/{card_id}/persona").json()["suggested"] is None


def give_profile(app, card_id: int) -> None:
    from sqlalchemy import text

    profile = {
        "bio": "Bouldering, bad puns, worse karaoke",
        "age": 29,
        "job": "Designer",
        "city": None,
        "facts": ["Dog person"],
        "prompts": [{"question": "A perfect first date", "answer": "Tacos, then a walk with no destination"}],
    }
    with app.state.engine.begin() as db:
        db.execute(
            text("UPDATE cards SET profile = CAST(:profile AS jsonb) WHERE id = :id"),
            {"profile": json.dumps(profile), "id": card_id},
        )


def test_the_matchs_profile_steers_the_persona_pick_and_the_draft(app, client, llm):
    write_profile(app, client, llm, "Short, lowercase.")
    card_id = card(client)
    give_profile(app, card_id)

    llm.reply = drafted("tacos first, puns after?", persona="playful", persona_reason="puns in her bio")
    client.post(f"/cards/{card_id}/drafts")

    prompt = llm.prompts[-1]
    block = prompt.split("<match_profile>")[1].split("</match_profile>")[0]
    assert "bio: Bouldering, bad puns, worse karaoke" in block
    assert "age: 29" in block and "job: Designer" in block and "city" not in block
    assert "facts: Dog person" in block
    assert "prompt: A perfect first date / Tacos, then a walk with no destination" in block
    assert "from their profile, the match read and how the chat is going" in prompt
    assert client.get(f"/cards/{card_id}/persona").json()["reason"] == "puns in her bio"


def test_the_match_read_reads_the_profile(app, client, llm):
    card_id = card(client)
    give_profile(app, card_id)

    llm.reply = "[]"
    client.post(f"/cards/{card_id}/read")

    assert "bio: Bouldering, bad puns, worse karaoke" in llm.prompts[-1]
