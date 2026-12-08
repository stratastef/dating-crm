"""Embeddings: text to vectors for search by meaning, through Gemini's embedding model.

`embed()` is the one way to embed text. It uses `GEMINI_API_KEY`, the key the Jev checks use, and records
its cost against the user's AI budget like any paid model. Without a key, at the budget cap or when Google
cannot be reached it returns None: callers go on without search by meaning, and nothing breaks.
"""

import logging
import math
import os
from decimal import Decimal

import httpx
from sqlalchemy import Connection

from app import llm

log = logging.getLogger(__name__)

MODEL = "gemini-embedding-001"
DIMENSIONS = 768  # the `moments.embedding` column's size
URL = f"https://generativelanguage.googleapis.com/v1beta/models/{MODEL}:batchEmbedContents"
BATCH = 100  # texts per request
# USD per million input tokens, copied by hand from Google's price list: confirm it there.
PRICE_PER_MILLION = Decimal("0.15")
MAX_CHARS = 8000  # a text is cut to this before it is sent

transport: httpx.BaseTransport | None = None  # tests put a stub here; None is the real network


def _post(api_key: str, texts: list[str], task: str) -> list[list[float]]:
    """One request to Google: the vectors of `texts`, in order. Raises on any failure."""
    body = {
        "requests": [
            {
                "model": f"models/{MODEL}",
                "content": {"parts": [{"text": text}]},
                "taskType": task,
                "outputDimensionality": DIMENSIONS,
            }
            for text in texts
        ]
    }
    with httpx.Client(transport=transport, timeout=30) as client:
        response = client.post(URL, json=body, headers={"x-goog-api-key": api_key})
        response.raise_for_status()
        vectors = [item["values"] for item in response.json()["embeddings"]]
    if len(vectors) != len(texts) or any(len(vector) != DIMENSIONS for vector in vectors):
        raise ValueError("the embeddings do not match the texts")
    return vectors


def _unit(vector: list[float]) -> list[float]:
    # A shortened Gemini embedding is not normalised; cosine search wants it to be.
    norm = math.sqrt(sum(value * value for value in vector)) or 1.0
    return [value / norm for value in vector]


def embed(db: Connection, user_id: int, texts: list[str], task: str = "SEMANTIC_SIMILARITY") -> list[list[float]] | None:
    """The unit vectors of `texts`, in order, or None when they cannot be had (no key, budget cap, an error)."""
    api_key = os.environ.get("GEMINI_API_KEY")
    if not texts:
        return []
    if not api_key or llm.budget_reached(db, user_id):
        return None
    cut = [text[:MAX_CHARS] or " " for text in texts]
    vectors: list[list[float]] = []
    try:
        for start in range(0, len(cut), BATCH):
            vectors += _post(api_key, cut[start : start + BATCH], task)
    except (httpx.HTTPError, ValueError, KeyError, TypeError) as error:
        log.warning("embeddings unavailable: %r", error)
        return None
    finally:
        # Google does not return a token count for embeddings: about 4 characters a token.
        tokens = sum(len(text) for text in cut[: len(vectors)]) // 4
        if tokens:
            llm.record(db, user_id, "embed", MODEL, PRICE_PER_MILLION * tokens / 1_000_000, input_tokens=tokens)
    return [_unit(vector) for vector in vectors]


def literal(vector: list[float]) -> str:
    """A vector as pgvector's text form, to bind as `CAST(:v AS vector)`."""
    return "[" + ",".join(f"{value:.6f}" for value in vector) + "]"
