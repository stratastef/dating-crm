"""the persona each card's drafts are written in, and the one each draft was written in

Revision ID: t72_card_personas
Revises: t73_match_profiles
"""

import sqlalchemy as sa
from alembic import op

from app.tenancy import user_id_column

revision = "t72_card_personas"
down_revision = "t73_match_profiles"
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
    # The persona a draft was written in; null on drafts written before personas.
    op.add_column("drafts", sa.Column("persona", sa.Text))


def downgrade() -> None:
    op.drop_column("drafts", "persona")
    op.drop_table("card_personas")
