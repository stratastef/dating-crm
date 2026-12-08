"""past chats the user imported, and the persona notes learned from them

Revision ID: t73_past_chats
Revises: t72_card_personas
"""

import sqlalchemy as sa
from alembic import op

from app.tenancy import user_id_column

revision = "t73_past_chats"
down_revision = "t72_card_personas"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # A chat the user imported to learn from: never a card, so no pipeline, autopilot or sync ever touches it.
    op.create_table(
        "past_chats",
        sa.Column("id", sa.BigInteger, sa.Identity(), primary_key=True),
        user_id_column(),
        sa.Column("app", sa.Text, nullable=False),  # the dating app, or `whatsapp`, `sms` and so on
        sa.Column("name", sa.Text, nullable=False),
        sa.Column("outcome", sa.Text),  # `date`, `number`, `fizzled` or `unmatched`; null when unknown
        sa.Column("outcome_evidence", sa.Text, nullable=False, server_default=""),
        sa.Column("outcome_by", sa.Text),  # `engine` (Claude's guess) or `user` (confirmed or changed)
        sa.Column("persona", sa.Text),  # the approach the user took in it, one of `personas.PERSONAS`
        # The card it was copied from, for a chat imported from a connected dating app; deleted with the card.
        sa.Column("card_id", sa.BigInteger, sa.ForeignKey("cards.id", ondelete="CASCADE"), unique=True),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
        sa.CheckConstraint("outcome IN ('date', 'number', 'fizzled', 'unmatched')", name="past_chats_outcome"),
        sa.CheckConstraint("outcome_by IN ('engine', 'user')", name="past_chats_outcome_by"),
    )
    op.create_table(
        "past_messages",
        sa.Column("id", sa.BigInteger, sa.Identity(), primary_key=True),
        user_id_column(),
        sa.Column(
            "past_chat_id", sa.BigInteger, sa.ForeignKey("past_chats.id", ondelete="CASCADE"), nullable=False, index=True
        ),
        sa.Column("sender", sa.Text, nullable=False),
        sa.Column("body", sa.Text, nullable=False),
        sa.Column("position", sa.Integer, nullable=False),  # order in the chat, from 0
        sa.CheckConstraint("sender IN ('me', 'them')", name="past_messages_sender"),
    )
    # What the persona-notes job learned: how the user does each persona (`persona` is its name), and what
    # fizzled (`persona` is `avoid`).
    op.create_table(
        "persona_notes",
        user_id_column(),
        sa.Column("persona", sa.Text, nullable=False),
        sa.Column("notes", sa.Text, nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
        sa.PrimaryKeyConstraint("user_id", "persona"),
    )


def downgrade() -> None:
    op.drop_table("persona_notes")
    op.drop_table("past_messages")
    op.drop_table("past_chats")
