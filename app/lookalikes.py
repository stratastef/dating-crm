"""Look-alikes: matches whose profiles have a similar vibe, and which personas worked on them.

Each card gets a profile vibe: its profile (bio, prompts, details) and its match read's lifestyle lines
(`interests`, `values`, `photos`, `texting_style`), embedded like moments. A draft for a new match looks up
the past matches with the nearest vibes whose chat has a result, and tells Claude which personas worked or
fizzled on them. The more the user's history grows, the better the hint.

The vibe never holds a protected trait: inferences with `protected_trait` set are left out here whatever the
user's opt-in, and the match read already drops anything naming an identifiable place (`jev.CHECKS`).
"""

from dataclasses import dataclass

from sqlalchemy import Connection, text

from app import embeddings
from app.card_lookup import profile_lines
from app.jobs import enqueue, handler

# The match-read kinds a vibe is built from: lifestyle, interests and style, nothing else.
VIBE_KINDS = ("interests", "values", "photos", "texting_style")
NEAREST = 10  # look-alikes read for a hint
MIN_LOOKALIKES = 3  # fewer than this with a result say too little: no hint
MIN_SIMILARITY = 0.5  # a match less alike than this is not a look-alike

# A card's result, from its stage: worked once numbers were swapped or a date set; fizzled when stalled or
# archived without either.
_RESULT = """
    CASE WHEN c.led_to_date OR c.stage IN ('number_swapped', 'date_set', 'dated', 'seeing_them') THEN 'worked'
         WHEN c.stalled_at IS NOT NULL OR c.stage = 'archived' THEN 'fizzled' END
"""


def queue_vibe(db: Connection, user_id: int, card_id: int) -> None:
    """Queue (re)building the card's vibe. Call it when its profile or match read changes."""
    waiting = db.execute(
        text(
            "SELECT 1 FROM jobs WHERE user_id = :user_id AND kind = 'match_vibe' AND status = 'queued'"
            " AND (payload->>'card_id')::bigint = :card_id"
        ),
        {"user_id": user_id, "card_id": card_id},
    ).first()
    if not waiting:
        enqueue(db, user_id, "match_vibe", {"card_id": card_id})


def digest(db: Connection, user_id: int, card_id: int) -> str:
    """The text a card's vibe is built from: its profile and its read's lifestyle lines, never a protected trait."""
    card = db.execute(
        text("SELECT profile FROM cards WHERE id = :id AND user_id = :user_id"), {"id": card_id, "user_id": user_id}
    ).one_or_none()
    if not card:
        return ""
    read = db.execute(
        text(
            """
            SELECT kind, coalesce(corrected, value) AS value FROM inferences
            WHERE card_id = :card_id AND user_id = :user_id AND kind = ANY(:kinds) AND protected_trait IS NULL
            ORDER BY kind
            """
        ),
        {"card_id": card_id, "user_id": user_id, "kinds": list(VIBE_KINDS)},
    ).all()
    return "\n".join([*profile_lines(card.profile), *(f"{row.kind}: {row.value}" for row in read)])


@handler("match_vibe")
def build_vibe(db: Connection, user_id: int, payload: dict) -> None:
    """Build the card's vibe. A card with nothing to go on, or a model that cannot embed, keeps no vibe."""
    card_id = payload["card_id"]
    text_ = digest(db, user_id, card_id)
    if not text_:
        db.execute(
            text("DELETE FROM match_vibes WHERE card_id = :card_id AND user_id = :user_id"),
            {"card_id": card_id, "user_id": user_id},
        )
        return
    vectors = embeddings.embed(db, user_id, [text_])
    db.execute(
        text(
            """
            INSERT INTO match_vibes (user_id, card_id, digest, embedding)
            VALUES (:user_id, :card_id, :digest, CAST(:embedding AS vector))
            ON CONFLICT (card_id) DO UPDATE SET digest = EXCLUDED.digest, embedding = EXCLUDED.embedding,
                updated_at = now()
            """
        ),
        {
            "user_id": user_id,
            "card_id": card_id,
            "digest": text_,
            "embedding": embeddings.literal(vectors[0]) if vectors else None,
        },
    )


@dataclass(frozen=True)
class Lookalike:
    card_id: int
    similarity: float
    result: str  # `worked` or `fizzled`
    persona: str | None


def nearest(db: Connection, user_id: int, card_id: int, exclude_card_id: int | None = None) -> list[Lookalike]:
    """The `NEAREST` other matches with the most similar vibe whose chat has a result, nearest first, leaving out
    `exclude_card_id` too (the replay test's source card, see `app/replay.py`)."""
    rows = db.execute(
        text(
            f"""
            WITH mine AS (SELECT embedding FROM match_vibes WHERE card_id = :card_id AND user_id = :user_id)
            SELECT v.card_id, 1 - (v.embedding <=> (SELECT embedding FROM mine)) AS similarity,
                   {_RESULT} AS result, coalesce(cp.persona, copy.persona) AS persona
            FROM match_vibes v
            JOIN cards c ON c.id = v.card_id AND c.user_id = v.user_id
            LEFT JOIN card_personas cp ON cp.card_id = c.id AND cp.user_id = c.user_id
            LEFT JOIN past_chats copy ON copy.card_id = c.id AND copy.user_id = c.user_id
            WHERE v.user_id = :user_id AND v.card_id <> :card_id AND v.card_id <> coalesce(CAST(:exclude AS bigint), 0)
              AND v.embedding IS NOT NULL
              AND (SELECT embedding FROM mine) IS NOT NULL AND {_RESULT} IS NOT NULL
            ORDER BY v.embedding <=> (SELECT embedding FROM mine)
            LIMIT :nearest
            """
        ),
        {"user_id": user_id, "card_id": card_id, "nearest": NEAREST, "exclude": exclude_card_id},
    ).all()
    return [
        Lookalike(row.card_id, float(row.similarity), row.result, row.persona)
        for row in rows
        if row.similarity >= MIN_SIMILARITY
    ]


def hint_lines(found: list[Lookalike]) -> list[str]:
    """The `<lookalikes>` block of the draft prompt: per persona, how often it worked or fizzled on look-alikes.
    Empty under `MIN_LOOKALIKES`."""
    if len(found) < MIN_LOOKALIKES:
        return []
    tally: dict[str, list[int]] = {}
    for match in found:
        counts = tally.setdefault(match.persona or "unknown", [0, 0])
        counts[0 if match.result == "worked" else 1] += 1
    ranked = sorted(tally.items(), key=lambda item: (item[1][0] - item[1][1], item[1][0]), reverse=True)
    return [
        f"the {len(found)} past matches with the most similar profiles:",
        *(f"{persona}: {worked} worked, {fizzled} fizzled" for persona, (worked, fizzled) in ranked),
    ]


def boosts(found: list[Lookalike]) -> dict[int, float]:
    """Card ID to similarity, for look-alikes whose chat worked: their moments rank higher (`moments.similar`)."""
    return {match.card_id: match.similarity for match in found if match.result == "worked"}
