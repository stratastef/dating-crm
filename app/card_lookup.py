"""Reads of one card that many modules share: the card itself, checked to be the user's, and its messages.

It imports no other feature module, so any of them can use it.
"""

from collections.abc import Iterable

from fastapi import HTTPException
from sqlalchemy import Connection, Row, text


def find_card(db: Connection, user_id: int, card_id: int, columns: str = "app, name, notes") -> Row | None:
    """The user's card, or None if they have no such card. `columns` is SQL from the caller's own code."""
    return db.execute(
        text(f"SELECT {columns} FROM cards WHERE id = :id AND user_id = :user_id"), {"id": card_id, "user_id": user_id}
    ).one_or_none()


def own_card(db: Connection, user_id: int, card_id: int, columns: str = "app, name, notes") -> Row:
    """The user's card, for a route: `404` if they have no such card."""
    card = find_card(db, user_id, card_id, columns)
    if not card:
        raise HTTPException(status_code=404, detail="card not found")
    return card


def conversation(db: Connection, user_id: int, card_id: int) -> list[Row]:
    """The card's messages as `(sender, body)`, oldest first."""
    return list(db.execute(
        text(
            "SELECT sender, body FROM messages WHERE card_id = :card_id AND user_id = :user_id ORDER BY sent_at, id"
        ),
        {"card_id": card_id, "user_id": user_id},
    ).all())


def chat_lines(messages: Iterable) -> list[str]:
    """Prompt lines for `(sender, body)` pairs; the sender is `me` or `them`."""
    return [f"{sender}: {body}" for sender, body in messages]


def unanswered(db: Connection, user_id: int, card_id: int) -> list[Row]:
    """The match's messages since the user's last one, oldest first: `id`, `body`, `handover`."""
    return list(db.execute(
        text(
            """
            SELECT id, body, handover FROM messages
            WHERE card_id = :card_id AND user_id = :user_id AND sender = 'them'
              AND sent_at > coalesce((SELECT max(sent_at) FROM messages WHERE card_id = :card_id
                                      AND user_id = :user_id AND sender = 'me'), '-infinity')
            ORDER BY sent_at, id
            """
        ),
        {"card_id": card_id, "user_id": user_id},
    ).all())


VIDEO_EXTENSIONS = (".mp4", ".mov", ".m4v")


def is_video(url: str) -> bool:
    """A card's media URL is a video (a profile video) rather than a photo, by its file extension."""
    return url.split("?")[0].split("#")[0].lower().endswith(VIDEO_EXTENSIONS)


def profile_lines(profile: dict | None) -> list[str]:
    """Prompt lines for a card's `profile` (`MatchProfile` in `app/cards.py`), skipping what the app did not say.
    Empty for a card with no profile."""
    profile = profile or {}
    details = [
        f"{label}: {profile[key]}"
        for key, label in (("age", "age"), ("job", "job"), ("school", "school"), ("city", "city"))
        if profile.get(key)
    ]
    return [
        *([f"bio: {profile['bio']}"] if profile.get("bio") else []),
        *details,
        *([f"facts: {'; '.join(profile['facts'])}"] if profile.get("facts") else []),
        *(f"prompt: {prompt['question']} / {prompt['answer']}" for prompt in profile.get("prompts") or []),
    ]


def moved_to(stage: str) -> str:
    """The SET clause that records a move into `stage` in `cards.stage_dates`, for an UPDATE that writes the stage as
    a literal next to `stage_changed_at = now()`. `stage` is one of the code's own stage names, never user input."""
    return f"stage_dates = stage_dates || jsonb_build_object('{stage}', now())"
