"""the day a card reached each stage, so the card can show its journey

Revision ID: t78_stage_dates
Revises: t76_swipe_profiles
"""

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects.postgresql import JSONB

revision = "t78_stage_dates"
down_revision = "t76_swipe_profiles"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # `{"chatting": "2026-12-06T...", ...}`: when the card last moved into each stage. Older cards know only their
    # current stage's time (`stage_changed_at`), which the card summary fills in.
    op.add_column("cards", sa.Column("stage_dates", JSONB, nullable=False, server_default=sa.text("'{}'::jsonb")))


def downgrade() -> None:
    op.drop_column("cards", "stage_dates")
