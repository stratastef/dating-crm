"""a snoozed card leaves Waiting for you until a set time

Revision ID: t79_snooze
Revises: t78_stage_dates
"""

import sqlalchemy as sa
from alembic import op

revision = "t79_snooze"
down_revision = "t78_stage_dates"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # Until this time the Pipeline lists the card as Snoozed and Today leaves it out. A message from the match ends it.
    op.add_column("cards", sa.Column("snoozed_until", sa.DateTime(timezone=True), nullable=True))


def downgrade() -> None:
    op.drop_column("cards", "snoozed_until")
