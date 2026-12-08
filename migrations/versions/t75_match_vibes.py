"""each match's profile vibe, embedded, to find look-alike matches

Revision ID: t75_match_vibes
Revises: t74_moments
"""

import sqlalchemy as sa
from alembic import op

from app.tenancy import user_id_column

revision = "t75_match_vibes"
down_revision = "t74_moments"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # One row per card: the text the vibe was built from (profile and allowed match-read lines) and its embedding.
    op.create_table(
        "match_vibes",
        user_id_column(),
        sa.Column("card_id", sa.BigInteger, sa.ForeignKey("cards.id", ondelete="CASCADE"), primary_key=True),
        sa.Column("digest", sa.Text, nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
    )
    op.execute("ALTER TABLE match_vibes ADD COLUMN embedding vector(384)")


def downgrade() -> None:
    op.drop_table("match_vibes")
