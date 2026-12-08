"""The replay test: how much each learned part of a draft (personas, example moments, look-alikes) is worth.

It takes replies the user really sent in imported chats that went well (a date or a number), has Claude draft each
one again from the chat up to that point, once per `Variant`, and scores each draft against what the user really
wrote. The chat a reply comes from is left out of the search, so a draft cannot copy it.

Each draft is written on a throwaway card inside a savepoint that is rolled back, so the replay leaves no card,
draft or persona pick behind. Claude's cost is still recorded (`llm.record()` uses its own connection) and counts
toward the user's budget.

The score is how close in meaning the draft is to the real reply (cosine similarity of their embeddings,
`app/embeddings.py`) and how close in length (shorter word count over longer). Close to the real reply means
"sounds like the user in that moment", not "would have worked better": it is a check that a part does not make
drafts drift from the user, and a way to tune the boosts and thresholds, not proof that a part gets more dates.

Leaks it does not plug: the style profile and the persona notes were written from every chat, the replayed one
included.

Run it from the server: `uv run python -m app.replay <user_id> [--samples 20] [--ablate] [--seed 1]`.
"""

import argparse
import json
import math
import random
from dataclasses import dataclass, field
from datetime import UTC, datetime, timedelta

from sqlalchemy import Connection, create_engine, text

from app import embeddings
from app.db import database_url
from app.drafts import CannotDraft, Variant, draft_for

SAMPLES = 20

BASELINE = "baseline"
FULL = "full"


def variants(ablate: bool) -> dict[str, Variant]:
    """The variants a replay drafts with: none of the learned parts against all of them, and with `ablate`, all but
    one, for each part."""
    found = {
        BASELINE: Variant(personas=False, moments=False, lookalikes=False, checks=False),
        FULL: Variant(checks=False),
    }
    if ablate:
        found |= {
            "no_personas": Variant(personas=False, checks=False),
            "no_moments": Variant(moments=False, checks=False),
            "no_lookalikes": Variant(lookalikes=False, checks=False),
        }
    return found


@dataclass(frozen=True)
class Sample:
    """One reply to draft again: the chat up to it, and what the user really wrote."""

    past_chat_id: int
    card_id: int | None  # the live card the past chat was copied from, if any
    app: str
    name: str
    before: list[tuple[str, str]]  # (sender, body), oldest first
    reply: str


def samples(db: Connection, user_id: int, count: int, seed: int) -> list[Sample]:
    """Up to `count` of the user's replies from imported chats that led to a date or a number, picked at random
    (the same ones for the same `seed`). Each run of the user's messages is one reply."""
    chats = db.execute(
        text(
            "SELECT id, card_id, app, name FROM past_chats"
            " WHERE user_id = :user_id AND outcome IN ('date', 'number') ORDER BY id"
        ),
        {"user_id": user_id},
    ).all()
    found: list[Sample] = []
    for chat in chats:
        lines = [
            (row.sender, row.body)
            for row in db.execute(
                text(
                    "SELECT sender, body FROM past_messages WHERE past_chat_id = :id AND user_id = :user_id"
                    " ORDER BY position"
                ),
                {"id": chat.id, "user_id": user_id},
            )
        ]
        index = 0
        while index < len(lines):
            if lines[index][0] != "me":
                index += 1
                continue
            end = index
            while end < len(lines) and lines[end][0] == "me":
                end += 1
            reply = "\n".join(body for _, body in lines[index:end])
            found.append(Sample(chat.id, chat.card_id, chat.app, chat.name, lines[:index], reply))
            index = end
    random.Random(seed).shuffle(found)
    return found[:count]


def _throwaway_card(db: Connection, user_id: int, sample: Sample) -> int:
    """A card holding the chat up to the reply, with the source card's profile and vibe when there is one."""
    source = None
    if sample.card_id is not None:
        source = db.execute(
            text("SELECT app, name, notes, profile FROM cards WHERE id = :id AND user_id = :user_id"),
            {"id": sample.card_id, "user_id": user_id},
        ).one_or_none()
    card_id = db.execute(
        text(
            "INSERT INTO cards (user_id, app, name, stage, notes, profile)"
            " VALUES (:user_id, :app, :name, 'matched', :notes, CAST(:profile AS jsonb)) RETURNING id"
        ),
        {
            "user_id": user_id,
            "app": source.app if source else sample.app,
            "name": source.name if source else sample.name,
            "notes": source.notes if source else "",
            "profile": json.dumps(source.profile if source else {}),
        },
    ).scalar_one()
    # Stored directly, not through `insert_message()`, so nothing a new message sets off (jobs, autopilot) runs.
    start = datetime.now(UTC) - timedelta(minutes=len(sample.before) + 1)
    for position, (sender, body) in enumerate(sample.before):
        db.execute(
            text(
                "INSERT INTO messages (user_id, card_id, sender, body, sent_at)"
                " VALUES (:user_id, :card_id, :sender, :body, :sent_at)"
            ),
            {
                "user_id": user_id,
                "card_id": card_id,
                "sender": sender,
                "body": body,
                "sent_at": start + timedelta(minutes=position),
            },
        )
    if sample.card_id is not None:
        db.execute(
            text(
                "INSERT INTO match_vibes (user_id, card_id, digest, embedding)"
                " SELECT user_id, :card_id, digest, embedding FROM match_vibes WHERE card_id = :source AND user_id = :user_id"
            ),
            {"user_id": user_id, "card_id": card_id, "source": sample.card_id},
        )
    return card_id


def draft_again(db: Connection, user_id: int, sample: Sample, variant: Variant) -> str | None:
    """Claude's draft of the sample's reply under `variant`, or None when no draft could be written. Leaves nothing
    behind in the database."""
    savepoint = db.begin_nested()
    try:
        card_id = _throwaway_card(db, user_id, sample)
        replay = Variant(
            personas=variant.personas,
            moments=variant.moments,
            lookalikes=variant.lookalikes,
            checks=False,
            exclude_past_chat_id=sample.past_chat_id,
            exclude_card_id=sample.card_id,
        )
        draft, _ = draft_for(db, user_id, card_id, offer=False, variant=replay)
        return draft.original
    except CannotDraft:
        return None
    finally:
        savepoint.rollback()


def _cosine(a: list[float], b: list[float]) -> float:
    dot = sum(x * y for x, y in zip(a, b, strict=True))
    norm = math.sqrt(sum(x * x for x in a)) * math.sqrt(sum(y * y for y in b))
    return dot / norm if norm else 0.0


def _length_match(draft: str, reply: str) -> float:
    words = len(draft.split()), len(reply.split())
    return min(words) / max(words) if max(words) else 1.0


@dataclass
class Tally:
    """One variant's scores over the samples it drafted."""

    meaning: list[float] = field(default_factory=list)
    length: list[float] = field(default_factory=list)
    wins: int = 0  # samples where it was closer in meaning than the baseline
    compared: int = 0
    failed: int = 0

    def summary(self) -> dict:
        def mean(values: list[float]) -> float | None:
            return round(sum(values) / len(values), 4) if values else None

        return {
            "drafted": len(self.meaning),
            "failed": self.failed,
            "meaning": mean(self.meaning),
            "length": mean(self.length),
            "beats_baseline": round(self.wins / self.compared, 3) if self.compared else None,
        }


def replay(db: Connection, user_id: int, count: int = SAMPLES, ablate: bool = False, seed: int = 1) -> dict:
    """Replay `count` replies under each variant. Returns per variant: drafts written and failed, mean meaning and
    length match to the real reply, and the share of samples where it was closer in meaning than the baseline."""
    chosen = variants(ablate)
    tallies = {name: Tally() for name in chosen}
    for sample in samples(db, user_id, count, seed):
        drafts = {name: draft_again(db, user_id, sample, variant) for name, variant in chosen.items()}
        written = {name: draft for name, draft in drafts.items() if draft}
        for name in chosen.keys() - written.keys():
            tallies[name].failed += 1
        vectors = embeddings.embed(db, user_id, [sample.reply, *written.values()])
        if not vectors:
            raise RuntimeError("embeddings are unavailable, so drafts cannot be scored")
        meaning = {name: _cosine(vectors[0], vector) for name, vector in zip(written, vectors[1:], strict=True)}
        for name, draft in written.items():
            tallies[name].meaning.append(meaning[name])
            tallies[name].length.append(_length_match(draft, sample.reply))
            if name != BASELINE and BASELINE in meaning:
                tallies[name].compared += 1
                tallies[name].wins += meaning[name] > meaning[BASELINE]
    return {name: tally.summary() for name, tally in tallies.items()}


def main() -> None:
    parser = argparse.ArgumentParser(description="Replay past replies with and without the learned parts of a draft.")
    parser.add_argument("user_id", type=int)
    parser.add_argument("--samples", type=int, default=SAMPLES)
    parser.add_argument("--ablate", action="store_true", help="also drop each learned part on its own")
    parser.add_argument("--seed", type=int, default=1)
    args = parser.parse_args()
    with create_engine(database_url()).begin() as db:
        results = replay(db, args.user_id, args.samples, args.ablate, args.seed)
    print(f"{'variant':<15}{'drafted':>9}{'failed':>8}{'meaning':>9}{'length':>8}{'beats baseline':>16}")
    for name, row in results.items():
        cells = [row["meaning"], row["length"], row["beats_baseline"]]
        shown = ["-" if cell is None else f"{cell:.3f}" for cell in cells]
        print(f"{name:<15}{row['drafted']:>9}{row['failed']:>8}{shown[0]:>9}{shown[1]:>8}{shown[2]:>16}")


if __name__ == "__main__":
    main()
