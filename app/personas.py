"""Personas: the approach each match's drafts take, such as playful or sincere.

Claude picks a card's persona and may switch it at each draft while it is automatic. Once the user chooses
one it holds: Claude only suggests another, and the user accepts it, picks another or hands the choice back.
The persona is the approach; the style profile (the user's voice) and the match style (how the match texts)
still shape every draft.
"""

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel
from sqlalchemy import Connection, Row, text

from app.auth import CurrentUser, Db
from app.card_lookup import own_card

router = APIRouter()

# The personas a card can have, and what each tells Claude. The app shows `description` in the picker.
PERSONAS: dict[str, str] = {
    "playful": "light and fun: banter, gentle teasing, silly hypotheticals",
    "flirty": "warm and a little forward: compliments, chemistry, a hint of suggestion, never crude",
    "witty": "dry and clever: understated humour, wordplay, callbacks to earlier messages",
    "sincere": "warm and curious: genuine questions, shares a little of yourself, listens",
    "chill": "low-key and easygoing: short, relaxed, no pressure, matches their pace",
    "direct": "confident and clear: moves toward meeting, suggests a plan, no games",
}


# The `persona_notes` row for what fizzled in the user's past chats; the other rows are named by persona.
AVOID = "avoid"

# How sure Claude must be (`persona_confidence`, 0 to 1) to switch an automatic persona or suggest another.
SURE = 0.7


class Option(BaseModel):
    name: str
    description: str


class Persona(BaseModel):
    persona: str | None  # null until Claude picks one at the first draft or the user chooses
    chosen_by: str  # `engine`: Claude picks and switches it; `user`: held until the user changes it
    reason: str  # why it was picked, in a few words; empty for a user's choice
    suggested: str | None  # Claude's suggestion while the user's choice holds and Claude would pick another
    suggested_reason: str
    options: list[Option]


class Choice(BaseModel):
    persona: str | None  # a name from `PERSONAS`, or null to hand the choice back to Claude


_OPTIONS = [Option(name=name, description=description) for name, description in PERSONAS.items()]


def current(db: Connection, user_id: int, card_id: int) -> Row | None:
    """The card's persona row: `persona`, `chosen_by`, `reason`, `suggested`, `suggested_reason`; None if unset."""
    return db.execute(
        text(
            "SELECT persona, chosen_by, reason, suggested, suggested_reason FROM card_personas"
            " WHERE card_id = :card_id AND user_id = :user_id"
        ),
        {"card_id": card_id, "user_id": user_id},
    ).one_or_none()


def notes(db: Connection, user_id: int) -> dict[str, str]:
    """What the `persona_notes` job learned from past chats (`app/past_chats.py`): persona name to how this user
    does it, and `AVOID` to what fizzled. Empty until the user imports and labels past chats."""
    rows = db.execute(
        text("SELECT persona, notes FROM persona_notes WHERE user_id = :user_id"), {"user_id": user_id}
    ).all()
    return {row.persona: row.notes for row in rows}


def prompt_lines(row: Row | None, learned: dict[str, str] | None = None) -> list[str]:
    """The `<persona>` block of the draft prompt: the options, with how this user does each one when learned,
    and who decides this card's persona."""
    learned = learned or {}
    lines = [
        f"{name}: {description}" + (f". The way this person does it: {learned[name]}" if learned.get(name) else "")
        for name, description in PERSONAS.items()
    ]
    if row and row.chosen_by == "user":
        return [
            *lines,
            f"chosen by the person: {row.persona}. Write in it.",
            "As `persona`, name the one from this list that would suit the match best now, from their profile, the"
            " match read and how the chat is going; name this one unless"
            f" you are at least {SURE:.0%} sure the chat calls for another.",
        ]
    now = f"current: {row.persona} ({row.reason})" if row else "none yet"
    return [
        *lines,
        f"automatic, {now}. Pick the one from this list that suits the match now, from their profile, the match"
        " read and how the chat is going, and write in it; keep the"
        f" current one unless you are at least {SURE:.0%} sure the chat calls for another. Name it as `persona`.",
    ]


def record_pick(db: Connection, user_id: int, card_id: int, name: str, reason: str, confidence: float) -> str | None:
    """Store the persona Claude named with a draft, and return the persona the draft was written in.

    The first pick sets the card's persona whatever the confidence. After that, while automatic, Claude's
    pick replaces the persona only when its `confidence` is at least `SURE`, so the persona does not flip
    from one draft to the next. While the user's choice holds, a different pick at `SURE` or more is stored
    as a suggestion, and a pick that matches their choice clears it. A name not in `PERSONAS` changes nothing.
    """
    row = current(db, user_id, card_id)
    name = name.strip().lower()
    if name not in PERSONAS:
        return row.persona if row else None
    reason = reason.strip()
    sure = confidence >= SURE
    if row and row.chosen_by == "user":
        if name == row.persona:
            suggested, why = None, ""
        elif sure:
            suggested, why = name, reason
        else:
            return row.persona  # not sure enough to bother the user; an earlier suggestion stays
        db.execute(
            text(
                "UPDATE card_personas SET suggested = :suggested, suggested_reason = :reason, updated_at = now()"
                " WHERE card_id = :card_id AND user_id = :user_id"
            ),
            {"suggested": suggested, "reason": why, "card_id": card_id, "user_id": user_id},
        )
        return row.persona
    if row and name != row.persona and not sure:
        return row.persona
    db.execute(
        text(
            """
            INSERT INTO card_personas (user_id, card_id, persona, chosen_by, reason)
            VALUES (:user_id, :card_id, :persona, 'engine', :reason)
            ON CONFLICT (card_id) DO UPDATE SET persona = EXCLUDED.persona, reason = EXCLUDED.reason,
                suggested = NULL, suggested_reason = '', updated_at = now()
            """
        ),
        {"user_id": user_id, "card_id": card_id, "persona": name, "reason": reason},
    )
    return name


def _present(row: Row | None) -> Persona:
    if not row:
        return Persona(persona=None, chosen_by="engine", reason="", suggested=None, suggested_reason="", options=_OPTIONS)
    return Persona(**row._mapping, options=_OPTIONS)


@router.get("/cards/{card_id}/persona", response_model=Persona)
def read(card_id: int, user: CurrentUser, db: Db):
    """The card's persona, who chose it, Claude's suggestion if any, and the personas to pick from."""
    own_card(db, user.id, card_id)
    return _present(current(db, user.id, card_id))


@router.put("/cards/{card_id}/persona", response_model=Persona)
def choose(card_id: int, choice: Choice, user: CurrentUser, db: Db):
    """The user chooses the card's persona, held until they change it; accepting Claude's suggestion is the same
    call. `null` hands the choice back to Claude, which keeps the current persona until a draft switches it."""
    own_card(db, user.id, card_id)
    if choice.persona is None:
        db.execute(
            text(
                "UPDATE card_personas SET chosen_by = 'engine', reason = 'handed back to Claude', suggested = NULL,"
                " suggested_reason = '', updated_at = now() WHERE card_id = :card_id AND user_id = :user_id"
            ),
            {"card_id": card_id, "user_id": user.id},
        )
        return _present(current(db, user.id, card_id))
    if choice.persona not in PERSONAS:
        raise HTTPException(status_code=422, detail=f"unknown persona; one of {', '.join(PERSONAS)}")
    db.execute(
        text(
            """
            INSERT INTO card_personas (user_id, card_id, persona, chosen_by, reason)
            VALUES (:user_id, :card_id, :persona, 'user', '')
            ON CONFLICT (card_id) DO UPDATE SET persona = EXCLUDED.persona, chosen_by = 'user', reason = '',
                suggested = NULL, suggested_reason = '', updated_at = now()
            """
        ),
        {"user_id": user.id, "card_id": card_id, "persona": choice.persona},
    )
    return _present(current(db, user.id, card_id))
