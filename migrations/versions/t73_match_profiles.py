"""the match's own profile on its card: bio, prompts and details, and one photo row per URL

Revision ID: t73_match_profiles
Revises: review_first_syncs
"""

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects.postgresql import JSONB

revision = "t73_match_profiles"
down_revision = "review_first_syncs"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # What the dating app shows about the match, as the last sync read it (`MatchProfile` in app/cards.py).
    op.add_column("cards", sa.Column("profile", JSONB, nullable=False, server_default=sa.text("'{}'::jsonb")))
    # Sync stores the app's photos on each run, so a URL is stored once per card.
    op.execute(
        """
        DELETE FROM card_photos a USING card_photos b
        WHERE a.card_id = b.card_id AND a.url = b.url AND a.id > b.id
        """
    )
    op.create_unique_constraint("uq_card_photos_card_url", "card_photos", ["card_id", "url"])


def downgrade() -> None:
    op.drop_constraint("uq_card_photos_card_url", "card_photos")
    op.drop_column("cards", "profile")
