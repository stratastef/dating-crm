"""the persona each card's drafts are written in

Revision ID: t72_card_personas
Revises: review_first_syncs
"""

import sqlalchemy as sa
from alembic import op

from app.tenancy import user_id_column

revision = "t72_card_personas"
down_revision = "review_first_syncs"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # One row per card once a persona is set. `chosen_by` is `engine` (Claude picks and may switch it at each draft)
    # or `user` (held until the user changes it; Claude may only suggest another, in `suggested`).
    op.create_table(
        "card_personas",
        user_id_column(),
        sa.Column("card_id", sa.BigInteger, sa.ForeignKey("cards.id", ondelete="CASCADE"), primary_key=True),
        sa.Column("persona", sa.Text, nullable=False),
        sa.Column("chosen_by", sa.Text, nullable=False),
        sa.Column("reason", sa.Text, nullable=False, server_default=""),
        sa.Column("suggested", sa.Text),
        sa.Column("suggested_reason", sa.Text, nullable=False, server_default=""),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
        sa.CheckConstraint("chosen_by IN ('engine', 'user')", name="card_personas_chosen_by"),
    )


def downgrade() -> None:
    op.drop_table("card_personas")
