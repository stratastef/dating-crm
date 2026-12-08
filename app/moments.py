"""Moments: the unit GoodHour searches when it drafts. A moment is what the other person said and how the user
replied, cut from an imported past chat or a live card, and embedded so drafts find the past moments most like
the one at hand, from chats that went well, by meaning rather than by shared words.

Chats are cut into moments whenever they change (`rebuild()`), and the `embed_moments` job embeds the new ones
in batches. `similar()` is the search. With no embeddings (no key, the budget cap) it finds nothing and drafts
fall back to `voice.similar_chats()`.
"""

import json
from dataclasses import dataclass

from sqlalchemy import Connection, text

from app import embeddings
from app.jobs import enqueue, handler

CONTEXT_LINES = 4  # lines before the user's reply that make a moment's context
CANDIDATES = 50  # nearest moments read before they are ranked by outcome and persona
PER_CHAT = 2  # at most this many moments from one chat, so the examples are not all one conversation
EMBED_LIMIT = 500  # moments one `embed_moments` run embeds; it queues itself again for the rest

# How much more a moment counts than an equally similar one, by its chat's outcome and persona.
OUTCOME_BOOST = {"date": 1.2, "number": 1.1}
GOOD_DATE_BOOST = 1.25  # a live chat whose date the user rated good
PERSONA_BOOST = 1.2
LOOKALIKE_BOOST = 1.3  # a moment from a match with an identical profile vibe; scaled by how alike


def _line(sender: str, body: str) -> str:
    return f"{sender}: {body}"


def split(lines: list[tuple[str, str]]) -> list[tuple[str, str]]:
    """A chat's `(sender, body)` lines, oldest first, as `(context, reply)` moments: each run of the user's
    messages is a reply, and the `CONTEXT_LINES` lines before it are its context (empty for an opener)."""
    moments = []
    index = 0
    while index < len(lines):
        if lines[index][0] != "me":
            index += 1
            continue
        end = index
        while end < len(lines) and lines[end][0] == "me":
            end += 1
        context = "\n".join(_line(*line) for line in lines[max(0, index - CONTEXT_LINES) : index])
        moments.append((context, "\n".join(body for _, body in lines[index:end])))
        index = end
    return moments


def _searchable(context: str, reply: str) -> str:
    """What is embedded for a moment: its context, or for an opener what it opened with."""
    return context or f"opening message: {reply}"


def rebuild(db: Connection, user_id: int, *, past_chat_id: int | None = None, card_id: int | None = None) -> None:
    """Cut one chat into moments again. A moment whose text is unchanged keeps its embedding; a changed one is
    embedded again by the `embed_moments` job, which this queues."""
    if past_chat_id is not None:
        lines = db.execute(
            text(
                "SELECT sender, body FROM past_messages WHERE past_chat_id = :id AND user_id = :user_id"
                " ORDER BY position"
            ),
            {"id": past_chat_id, "user_id": user_id},
        ).all()
        owner, owner_id = "past_chat_id", past_chat_id
    else:
        lines = db.execute(
            text("SELECT sender, body FROM messages WHERE card_id = :id AND user_id = :user_id ORDER BY sent_at, id"),
            {"id": card_id, "user_id": user_id},
        ).all()
        owner, owner_id = "card_id", card_id
    cut = split([(line.sender, line.body) for line in lines])
    for position, (context, reply) in enumerate(cut):
        db.execute(
            text(
                f"""
                INSERT INTO moments (user_id, {owner}, position, context, reply)
                VALUES (:user_id, :owner_id, :position, :context, :reply)
                ON CONFLICT ({owner}, position) DO UPDATE SET context = EXCLUDED.context, reply = EXCLUDED.reply,
                    embedding = CASE WHEN moments.context = EXCLUDED.context AND moments.reply = EXCLUDED.reply
                                     THEN moments.embedding END
                """
            ),
            {"user_id": user_id, "owner_id": owner_id, "position": position, "context": context, "reply": reply},
        )
    db.execute(
        text(f"DELETE FROM moments WHERE {owner} = :owner_id AND user_id = :user_id AND position >= :count"),
        {"owner_id": owner_id, "user_id": user_id, "count": len(cut)},
    )
    queue_embedding(db, user_id)


def _queue_once(db: Connection, user_id: int, kind: str, payload: dict | None = None) -> None:
    """Queue a job unless one of its kind, with the same payload, is already waiting."""
    waiting = db.execute(
        text(
            "SELECT 1 FROM jobs WHERE user_id = :user_id AND kind = :kind AND status = 'queued'"
            " AND payload = CAST(:payload AS jsonb)"
        ),
        {"user_id": user_id, "kind": kind, "payload": json.dumps(payload or {})},
    ).first()
    if not waiting:
        enqueue(db, user_id, kind, payload)


def queue_embedding(db: Connection, user_id: int) -> None:
    _queue_once(db, user_id, "embed_moments")


def queue_card(db: Connection, user_id: int, card_id: int) -> None:
    """Queue cutting a live card into moments again. `insert_message()` calls it for each of the user's messages."""
    _queue_once(db, user_id, "card_moments", {"card_id": card_id})


@handler("card_moments")
def rebuild_card(db: Connection, user_id: int, payload: dict) -> None:
    exists = db.execute(
        text("SELECT 1 FROM cards WHERE id = :id AND user_id = :user_id"), {"id": payload["card_id"], "user_id": user_id}
    ).first()
    if exists:  # the card may have been purged since
        rebuild(db, user_id, card_id=payload["card_id"])


@handler("embed_moments")
def embed_moments(db: Connection, user_id: int, payload: dict) -> None:
    """Embed the user's moments that have no embedding yet, `EMBED_LIMIT` at a time. Without embeddings it stops;
    the next change to a chat queues it again."""
    rows = db.execute(
        text(
            "SELECT id, context, reply FROM moments WHERE user_id = :user_id AND embedding IS NULL ORDER BY id LIMIT :limit"
        ),
        {"user_id": user_id, "limit": EMBED_LIMIT},
    ).all()
    vectors = embeddings.embed(db, user_id, [_searchable(row.context, row.reply) for row in rows])
    if not vectors:
        return
    for row, vector in zip(rows, vectors, strict=True):
        db.execute(
            text("UPDATE moments SET embedding = CAST(:vector AS vector) WHERE id = :id AND user_id = :user_id"),
            {"vector": embeddings.literal(vector), "id": row.id, "user_id": user_id},
        )
    if len(rows) == EMBED_LIMIT:
        enqueue(db, user_id, "embed_moments")


@dataclass(frozen=True)
class Moment:
    context: str
    reply: str
    outcome: str  # `date` or `number`
    persona: str | None
    score: float  # similarity times the boosts


def similar(
    db: Connection,
    user_id: int,
    card_id: int,
    query: str,
    persona: str | None = None,
    limit: int = 5,
    lookalikes: dict[int, float] | None = None,
    exclude_past_chat_id: int | None = None,
) -> list[Moment]:
    """The past moments most like `query` (the card's last lines, or what an opener goes from), from chats that
    went well and not from this card, ranked by similarity with the outcome and persona boosts. Empty when
    nothing can be embedded. A moment from a look-alike match (`lookalikes`: card ID to profile similarity, see
    `app/lookalikes.py`) ranks as if up to `LOOKALIKE_BOOST` times as similar. `exclude_past_chat_id` leaves one
    past chat out (the replay test drafts replies from it, see `app/replay.py`)."""
    vectors = embeddings.embed(db, user_id, [query])
    if not vectors:
        return []
    rows = db.execute(
        text(
            """
            SELECT m.past_chat_id, m.card_id, coalesce(m.card_id, p.card_id) AS source_card, m.context, m.reply,
                   c.date_rating,
                   1 - (m.embedding <=> CAST(:query AS vector)) AS similarity,
                   coalesce(p.outcome, CASE WHEN c.led_to_date THEN 'date' END) AS outcome,
                   coalesce(p.persona, cp.persona) AS persona
            FROM moments m
            LEFT JOIN past_chats p ON p.id = m.past_chat_id AND p.user_id = m.user_id
            LEFT JOIN cards c ON c.id = m.card_id AND c.user_id = m.user_id
            LEFT JOIN card_personas cp ON cp.card_id = m.card_id AND cp.user_id = m.user_id
            WHERE m.user_id = :user_id AND m.embedding IS NOT NULL AND m.card_id IS DISTINCT FROM :card_id
              AND p.card_id IS DISTINCT FROM :card_id
              AND coalesce(m.past_chat_id, 0) <> coalesce(CAST(:exclude AS bigint), -1)
              AND (p.outcome IN ('date', 'number') OR c.led_to_date)
              -- a card copied into a past chat counts once, as the past chat
              AND NOT EXISTS (SELECT 1 FROM past_chats copy WHERE copy.card_id = m.card_id AND copy.user_id = m.user_id)
            ORDER BY m.embedding <=> CAST(:query AS vector)
            LIMIT :candidates
            """
        ),
        {
            "user_id": user_id,
            "card_id": card_id,
            "query": embeddings.literal(vectors[0]),
            "candidates": CANDIDATES,
            "exclude": exclude_past_chat_id,
        },
    ).all()
    from app.cards import is_good_date  # here, not at the top: `app.cards` imports this module

    def score(row) -> float:
        return (
            row.similarity
            * OUTCOME_BOOST.get(row.outcome, 1)
            * (GOOD_DATE_BOOST if is_good_date(row.date_rating) else 1)
            * (PERSONA_BOOST if persona and row.persona == persona else 1)
            * (1 + (LOOKALIKE_BOOST - 1) * (lookalikes or {}).get(row.source_card, 0))
        )

    found: list[Moment] = []
    per_chat: dict[tuple, int] = {}
    for row in sorted(rows, key=score, reverse=True):
        chat = (row.past_chat_id, row.card_id)
        if per_chat.get(chat, 0) >= PER_CHAT:
            continue
        per_chat[chat] = per_chat.get(chat, 0) + 1
        found.append(Moment(row.context, row.reply, row.outcome, row.persona, round(score(row), 4)))
        if len(found) == limit:
            break
    return found


def query_for(lines: list[tuple[str, str]], notes: str) -> str:
    """What to search with for a card: its last lines, as a moment's context reads, or for an opener its notes."""
    if not lines:
        return f"opening message: {notes}"
    return "\n".join(_line(*line) for line in lines[-CONTEXT_LINES:])
