"""moments of chats, embedded for search with pgvector, and a lesson per past chat

Revision ID: t74_moments
Revises: t73_past_chats
"""

import sqlalchemy as sa
from alembic import op

from app.tenancy import user_id_column

revision = "t74_moments"
down_revision = "t73_past_chats"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.execute("CREATE EXTENSION IF NOT EXISTS vector")
    # A moment: what the other person said (`context`, the lines before) and how the user replied (`reply`). It
    # belongs to an imported past chat or to a live card. `embedding` is null until the `embed_moments` job runs.
    op.create_table(
        "moments",
        sa.Column("id", sa.BigInteger, sa.Identity(), primary_key=True),
        user_id_column(),
        sa.Column("past_chat_id", sa.BigInteger, sa.ForeignKey("past_chats.id", ondelete="CASCADE")),
        sa.Column("card_id", sa.BigInteger, sa.ForeignKey("cards.id", ondelete="CASCADE")),
        sa.Column("position", sa.Integer, nullable=False),  # the moment's order in its chat, from 0
        sa.Column("context", sa.Text, nullable=False),
        sa.Column("reply", sa.Text, nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
        sa.CheckConstraint("(past_chat_id IS NULL) <> (card_id IS NULL)", name="moments_one_chat"),
        sa.UniqueConstraint("past_chat_id", "position"),
        sa.UniqueConstraint("card_id", "position"),
    )
    # 384 dimensions: `embeddings.DIMENSIONS`. Search is exact over one user's moments (by the `user_id` index).
    # shortcut: no ANN index. Add HNSW with `hnsw.iterative_scan` if one user passes about 100,000 moments.
    op.execute("ALTER TABLE moments ADD COLUMN embedding vector(384)")
    op.add_column("past_chats", sa.Column("lesson", sa.Text, nullable=False, server_default=""))


def downgrade() -> None:
    op.drop_column("past_chats", "lesson")
    op.drop_table("moments")
