"""Embeddings: text to vectors for search by meaning, with a small open model run on this server.

`embed()` is the one way to embed text. The model (`MODEL`, through `fastembed` on ONNX Runtime) runs inside
the API and the worker, so no chat leaves the server and nothing is paid per call (the owner's choice,
2026-12-07). The Docker image downloads it at build time; `FASTEMBED_CACHE_PATH` says where. It is loaded
on first use and kept. When it cannot be loaded or fails, `embed()` returns None: callers go on without
search by meaning, and nothing breaks.
"""

import logging
from functools import cache

from sqlalchemy import Connection

log = logging.getLogger(__name__)

# 384 dimensions, English, about 70 MB quantized. The Dockerfile downloads the same name: change both together,
# and the `moments.embedding` column's size with a migration that clears the stored embeddings.
MODEL = "BAAI/bge-small-en-v1.5"
DIMENSIONS = 384
MAX_CHARS = 2000  # a text is cut to this before it is embedded; the model reads 512 tokens at most
BATCH = 64


@cache
def _model():
    from fastembed import TextEmbedding  # imported here: loading ONNX Runtime is slow, and tests never need it

    return TextEmbedding(MODEL)


def _vectors(texts: list[str]) -> list[list[float]]:
    """The model's vectors of `texts`, in order (fastembed normalises them). Tests replace this function."""
    return [vector.tolist() for vector in _model().embed(texts, batch_size=BATCH)]


def embed(db: Connection, user_id: int, texts: list[str]) -> list[list[float]] | None:
    """The unit vectors of `texts`, in order, or None when the model cannot be loaded or fails.

    `db` and `user_id` are unused today; they keep the signature of a paid provider, which would record its
    cost against the user's AI budget here.
    """
    if not texts:
        return []
    try:
        vectors = _vectors([text[:MAX_CHARS] or " " for text in texts])
    except Exception as error:  # any model failure means "no embeddings", never a failed draft
        log.warning("embeddings unavailable: %r", error)
        return None
    if len(vectors) != len(texts) or any(len(vector) != DIMENSIONS for vector in vectors):
        log.warning("embeddings unavailable: the model returned vectors of the wrong shape")
        return None
    return vectors


def literal(vector: list[float]) -> str:
    """A vector as pgvector's text form, to bind as `CAST(:v AS vector)`."""
    return "[" + ",".join(f"{value:.6f}" for value in vector) + "]"
