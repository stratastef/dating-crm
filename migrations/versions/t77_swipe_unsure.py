"""a swipe candidate the pre-screen is unsure about, and the one question it asks the user

Revision ID: t77_swipe_unsure
Revises: t76_swipe_profiles
"""

import sqlalchemy as sa
from alembic import op

revision = "t77_swipe_unsure"
down_revision = "t76_swipe_profiles"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # Set only when `suggestion` is `unsure`: the one thing the pre-screen asks the user to decide the profile.
    op.add_column("swipe_candidates", sa.Column("question", sa.Text, nullable=True))


def downgrade() -> None:
    op.execute("UPDATE swipe_candidates SET suggestion = 'pass' WHERE suggestion = 'unsure'")
    op.drop_column("swipe_candidates", "question")
