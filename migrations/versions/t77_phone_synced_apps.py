"""the dating apps the user's phone syncs itself, so the server never calls them

Revision ID: t77_phone_synced_apps
Revises: t76_swipe_profiles
"""

import sqlalchemy as sa
from alembic import op

from app.tenancy import user_id_column

revision = "t77_phone_synced_apps"
down_revision = "t76_swipe_profiles"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # One row per app the phone reads itself (Tinder through tinder.com in the app) and uploads. Such an app has
    # no session token on the server. A pasted token or copilot-only deletes the row.
    op.create_table(
        "phone_synced_apps",
        user_id_column(),
        sa.Column("app", sa.Text, nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
        sa.PrimaryKeyConstraint("user_id", "app"),
    )


def downgrade() -> None:
    op.drop_table("phone_synced_apps")
