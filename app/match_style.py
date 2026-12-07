"""Match style: how one match texts, measured from their own messages, and the check that holds a draft to it.

The style profile is the user's voice. The match style is the other half: the draft keeps the user's voice and
meets the match where they are on length, emoji and energy. It is measured, not inferred, so it costs no
Claude call, is the same on every draft, and grows with the chat. The match read's `texting_style` is
Claude's description next to it; this is the number behind it.
"""

import re
from collections.abc import Iterable
from dataclasses import dataclass
from statistics import median

# Fewer of the match's messages than this say too little: no style is stated and no draft is checked.
MIN_MESSAGES = 3
# The newest messages of the match are measured: their style now, not at the first hello.
RECENT = 20
# A draft may run to this many times the match's typical length, and never under `FLOOR_WORDS` words.
LENGTH_FACTOR = 2.0
FLOOR_WORDS = 12

# Pictographs, dingbats, flags and the joiners and modifiers that build emoji sequences.
_EMOJI = re.compile(
    "[\U0001f000-\U0001faff☀-➿⬀-⯿\U0001f1e6-\U0001f1ff‍️\U0001f3fb-\U0001f3ff]"
)
_LAUGH = re.compile(r"\b(?:a?ha(?:ha)+h?|he(?:he)+|lol+|lmao+|lmfao|rofl)\b|😂|🤣|😆", re.IGNORECASE)


def _words(body: str) -> int:
    return len(_EMOJI.sub(" ", body).split())


def has_emoji(body: str) -> bool:
    return bool(_EMOJI.search(body))


@dataclass(frozen=True)
class MatchStyle:
    """How the match texts, over their newest `RECENT` messages. Shares are 0 to 1."""

    messages: int  # how many of their messages this is measured from
    median_words: float
    emoji_share: float  # messages with at least one emoji
    question_share: float  # messages that ask something
    lowercase_share: float  # messages written with no capital letter
    exclaim_share: float  # messages with an exclamation mark
    laugh_share: float  # messages that laugh: haha, lol, 😂

    @property
    def max_words(self) -> int:
        """The longest a draft may be before the style check calls it too long."""
        return max(FLOOR_WORDS, round(self.median_words * LENGTH_FACTOR))

    @property
    def uses_emoji(self) -> bool:
        return self.emoji_share > 0


def measure(bodies: Iterable[str]) -> MatchStyle | None:
    """The match style from the match's messages, oldest first. None while they have sent under `MIN_MESSAGES`."""
    recent = [body for body in bodies if body.strip()][-RECENT:]
    if len(recent) < MIN_MESSAGES:
        return None

    def share(test) -> float:
        return round(sum(1 for body in recent if test(body)) / len(recent), 2)

    return MatchStyle(
        messages=len(recent),
        median_words=float(median(_words(body) for body in recent)),
        emoji_share=share(has_emoji),
        question_share=share(lambda body: "?" in body),
        lowercase_share=share(lambda body: any(c.isalpha() for c in body) and body == body.lower()),
        exclaim_share=share(lambda body: "!" in body),
        laugh_share=share(lambda body: bool(_LAUGH.search(body))),
    )


def _often(value: float) -> str:
    return "never" if value == 0 else "rarely" if value < 0.25 else "sometimes" if value < 0.6 else "usually"


def prompt_lines(style: MatchStyle | None) -> list[str]:
    """The match style as prompt lines: what was measured and the bounds the draft is checked against."""
    if style is None:
        return ["too few of their messages yet: write the way the style profile describes"]
    lines = [
        f"measured from their last {style.messages} messages",
        f"typical length: {style.median_words:g} words",
        f"emoji: {_often(style.emoji_share)}",
        f"questions: {_often(style.question_share)}",
        f"all lowercase: {_often(style.lowercase_share)}",
        f"exclamation marks: {_often(style.exclaim_share)}",
        f"laughing (haha, lol): {_often(style.laugh_share)}",
        f"your draft: at most {style.max_words} words",
    ]
    if not style.uses_emoji:
        lines.append("your draft: no emoji, they use none")
    return lines


def misses(body: str, style: MatchStyle | None) -> list[str]:
    """Where a draft falls outside the match style: `too_long` and `emoji`. Empty when it fits or no style yet."""
    if style is None:
        return []
    found = []
    if _words(body) > style.max_words:
        found.append("too_long")
    if not style.uses_emoji and has_emoji(body):
        found.append("emoji")
    return found


# What the rewrite is told for each miss.
MISS_NOTES = {
    "too_long": "it is longer than this match writes: cut it to at most {max_words} words",
    "emoji": "it has emoji and this match uses none: take them out",
}


def miss_lines(found: list[str], style: MatchStyle) -> list[str]:
    return [MISS_NOTES[miss].format(max_words=style.max_words) for miss in found]
