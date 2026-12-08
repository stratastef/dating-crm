"""a swipe candidate's profile beyond the bio: job, school, city, facts and prompts

Revision ID: t76_swipe_profiles
Revises: t75_match_vibes
"""

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects.postgresql import JSONB

revision = "t76_swipe_profiles"
down_revision = "t75_match_vibes"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # What the dating app shows about the profile (`MatchProfile` in app/cards.py), as a match's card keeps it.
    op.add_column("swipe_candidates", sa.Column("profile", JSONB, nullable=False, server_default=sa.text("'{}'::jsonb")))


def downgrade() -> None:
    op.drop_column("swipe_candidates", "profile")
