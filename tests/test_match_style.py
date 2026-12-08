from app.match_style import FLOOR_WORDS, measure, misses, prompt_lines
from tests.test_drafts import drafted, write_profile

SHORT_LOWERCASE = ["haha yes", "omg same", "where tho?", "lol fair", "ok deal"]


def chat(client, card_id: int, theirs: list[str]) -> None:
    for body in theirs:
        client.post(f"/cards/{card_id}/messages", json={"sender": "me", "body": "hey"})
        client.post(f"/cards/{card_id}/messages", json={"sender": "them", "body": body})


def test_the_match_style_is_measured_from_their_newest_messages():
    style = measure(["Hello there! How are you doing today?", *SHORT_LOWERCASE])

    assert style is not None
    assert style.messages == 6
    assert style.median_words == 2
    assert style.emoji_share == 0
    assert style.question_share == 0.33
    assert style.lowercase_share == 0.83
    assert style.laugh_share == 0.33
    assert style.max_words == FLOOR_WORDS


def test_too_few_messages_state_no_style_and_check_nothing():
    assert measure(["hi", "  ", "sure"]) is None
    assert misses("a very long draft " * 20, None) == []
    assert "too few" in prompt_lines(None)[0]


def test_emoji_count_as_style_not_as_words():
    style = measure(["yes 😂", "same 🙌🏽", "lol 😅"])

    assert style is not None and style.uses_emoji and style.median_words == 1
    assert misses("that sounds fun 😂", style) == []


def test_a_draft_is_checked_for_length_and_emoji_against_the_match():
    style = measure(SHORT_LOWERCASE)

    assert misses("ha deal", style) == []
    assert misses("deal 😂", style) == ["emoji"]
    assert misses(" ".join(["word"] * (FLOOR_WORDS + 1)), style) == ["too_long"]


def test_a_draft_is_written_with_the_match_style(app, client, llm):
    write_profile(app, client, llm, "Short, lowercase, teasing.")
    card_id = client.post("/cards", json={"app": "tinder", "name": "Sam"}).json()["id"]
    chat(client, card_id, SHORT_LOWERCASE)

    llm.reply = drafted("ha deal")
    client.post(f"/cards/{card_id}/drafts")

    prompt = llm.prompts[-1]
    assert "<match_style>" in prompt
    assert "typical length: 2 words" in prompt
    assert f"at most {FLOOR_WORDS} words" in prompt
    assert "no emoji, they use none" in prompt
    assert "<style_check>" not in prompt  # the draft fit: no rewrite


def test_a_draft_off_the_match_style_is_rewritten_once(app, client, llm):
    write_profile(app, client, llm, "Short, lowercase, teasing.")
    card_id = client.post("/cards", json={"app": "tinder", "name": "Sam"}).json()["id"]
    chat(client, card_id, SHORT_LOWERCASE)
    long = "honestly that sounds like such a great plan and I would love to hear more about it sometime soon 😂"
    calls = len(llm.prompts)

    llm.replies = [drafted(long), drafted("ha deal, where")]
    draft = client.post(f"/cards/{card_id}/drafts").json()

    assert draft["original"] == "ha deal, where"
    assert len(llm.prompts) == calls + 2
    check = llm.prompts[-1]
    assert f"your draft: {long}" in check
    assert f"at most {FLOOR_WORDS} words" in check and "take them out" in check


def test_a_rewrite_that_misses_as_much_keeps_the_first_draft(app, client, llm):
    write_profile(app, client, llm, "Short, lowercase, teasing.")
    card_id = client.post("/cards", json={"app": "tinder", "name": "Sam"}).json()["id"]
    chat(client, card_id, SHORT_LOWERCASE)

    llm.replies = [drafted("deal 😂"), "not json"]
    draft = client.post(f"/cards/{card_id}/drafts")

    assert draft.status_code == 201
    assert draft.json()["original"] == "deal 😂"


def test_a_new_match_is_drafted_from_the_style_profile_alone(app, client, llm):
    write_profile(app, client, llm, "Short, lowercase, teasing.")
    card_id = client.post("/cards", json={"app": "tinder", "name": "Sam"}).json()["id"]
    calls = len(llm.prompts)

    llm.reply = drafted("a long opener " * 10)
    client.post(f"/cards/{card_id}/drafts")

    assert len(llm.prompts) == calls + 1  # no style yet: nothing to hold the draft to
    assert "too few of their messages yet" in llm.prompts[-1]
