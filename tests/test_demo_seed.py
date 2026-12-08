from sqlalchemy import text

from app import demo_seed


def _user_id(app, email):
    with app.state.engine.begin() as connection:
        return connection.execute(text("SELECT id FROM users WHERE email = :email"), {"email": email}).scalar_one()


def test_demo_seed_fills_every_screen_and_can_be_seeded_again(app, client):
    user_id = _user_id(app, "user@example.com")
    for _ in range(2):  # a second run replaces the first instead of failing on duplicates
        with app.state.engine.begin() as connection:
            demo_seed.seed(connection, user_id)

    assert len(client.get("/cards").json()) == len(demo_seed.CARDS)
    kinds = {item["kind"] for item in client.get("/queue").json()}
    assert {"draft", "handover", "paid_item"} <= kinds
    assert len(client.get("/swipes").json()) == len(demo_seed.CANDIDATES)
    for path in ["/today", "/pipeline", "/dashboard", "/audit-log", "/preferences", "/bios/hinge", "/budget"]:
        assert client.get(path).status_code == 200


def test_demo_seed_remove_leaves_real_cards(app, client):
    user_id = _user_id(app, "user@example.com")
    real = client.post("/cards", json={"app": "tinder", "name": "Real", "stage": "matched"}).json()
    with app.state.engine.begin() as connection:
        demo_seed.seed(connection, user_id)
        demo_seed._remove(connection, user_id)

    assert [card["id"] for card in client.get("/cards").json()] == [real["id"]]
    assert client.get("/swipes").json() == []


def test_demo_seed_swipes_refills_the_swipe_tab_and_keeps_the_cards(app, client):
    user_id = _user_id(app, "user@example.com")
    with app.state.engine.begin() as connection:
        demo_seed.seed(connection, user_id)
        connection.execute(text("UPDATE swipe_candidates SET decision = 'like' WHERE user_id = :id"), {"id": user_id})
    assert client.get("/swipes").json() == []

    with app.state.engine.begin() as connection:
        demo_seed.seed_swipes(connection, user_id)

    assert len(client.get("/swipes").json()) == len(demo_seed.CANDIDATES)
    assert len(client.get("/cards").json()) == len(demo_seed.CARDS)


def test_demo_seed_turns_on_swipe_copilot_without_changing_a_chosen_level(app, client):
    user_id = _user_id(app, "user@example.com")
    client.put("/autonomy/chat", json={"level": "off"})
    with app.state.engine.begin() as connection:
        demo_seed.seed(connection, user_id)
        levels = dict(
            connection.execute(
                text("SELECT job, level FROM autonomy_settings WHERE user_id = :id"), {"id": user_id}
            ).all()
        )
    assert levels == {"chat": "off", "profile": "copilot", "swipe": "copilot"}


def test_demo_seed_gives_every_match_a_full_profile_with_a_wide_photo(app, client):
    user_id = _user_id(app, "user@example.com")
    with app.state.engine.begin() as connection:
        demo_seed.seed(connection, user_id)

    cards = {card["name"]: card for card in client.get("/cards").json()}
    assert all(card["profile"]["bio"] and card["profile"]["age"] for card in cards.values())
    assert len(cards["Maya"]["profile"]["prompts"]) == 3 and "Dog person" in cards["Maya"]["profile"]["facts"]
    maya = cards["Maya"]["photos"]
    assert len(maya) == 5 and maya[1] in demo_seed.VIDEOS and maya[-1].endswith("/1200/675")
    assert cards["Maya"]["lead_photo_url"] == maya[0]  # a photo, never the video
    assert set(demo_seed.PROFILES) == {card[0] for card in demo_seed.CARDS}
