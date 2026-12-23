# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Whether a card fits ONE page of the phone's review screen (card-code §2).

Every card, whatever made it (a draft, a split, a redraft, an edit, the SQL
cards, the migration, the repo deck), must show whole on a 360x640 dp
portrait phone at text scale 1.0 with its answer revealed. The layout is
pinned in ``DOCS-contract-card-code.md`` §2; the app's ``card_rules.dart``
mirrors these numbers and both sides check the golden vectors of
``contract/card_fit.json``.

The estimate is deliberately simple: each text field is wrapped greedily at
a fixed number of characters per line, a line costs its style's line height,
and the fields plus the gaps between them must stay within :data:`BUDGET`
(the card area less a 15% margin). The ``code`` field also has a hard
limit: at most :data:`CODE_MAX_LINES` lines of at most
:data:`CODE_MAX_CHARS` characters (monospace, never wrapped).
"""

from __future__ import annotations

from dataclasses import dataclass
import math
from typing import TYPE_CHECKING, Final

from tutor import math_parts

if TYPE_CHECKING:
    from collections.abc import Mapping

# The phone (dp, portrait, text scale 1.0; the status bar is hidden).
PHONE_WIDTH: Final = 360
PHONE_HEIGHT: Final = 640
NAV_BAR: Final = 48  # Android's navigation bar stays shown
ANSWER_BAR: Final = 64  # one 48 dp row + 12 dp earlier-grade marker + 4 dp
BODY_PAD_X: Final = 8  # review body padding, left and right
BODY_PAD_Y: Final = 4  # review body padding, top and bottom
CARD_PAD: Final = 12  # card inner padding, all sides
CONTENT_WIDTH: Final = PHONE_WIDTH - 2 * BODY_PAD_X - 2 * CARD_PAD  # 320
CONTENT_HEIGHT: Final = (  # 496
    PHONE_HEIGHT - NAV_BAR - ANSWER_BAR - 2 * BODY_PAD_Y - 2 * CARD_PAD
)
MARGIN: Final = 0.15  # room for font metrics the estimate does not model
BUDGET: Final = math.floor(CONTENT_HEIGHT * (1 - MARGIN))  # 421

# Per field: (line height in dp, characters per line) of its text style.
FRONT_STYLE: Final = (28, 28)  # titleLarge
BACK_STYLE: Final = (24, 38)  # bodyLarge
SMALL_STYLE: Final = (20, 44)  # bodyMedium: mnemonic and excerpt
SOURCE_LINE: Final = 20  # one line: the source's host only
# The excerpt is shown in quotes, one character on each side ("+2 chars"),
# attached to its first and last word.

# The code block: monospace, exactly 40 characters per line, never wrapped.
CODE_LINE: Final = 16
CODE_PAD: Final = 16  # 8 above + 8 below the lines
CODE_MAX_LINES: Final = 10
CODE_MAX_CHARS: Final = 40
TAB_CHARS: Final = 4  # a tab counts (and is shown) as 4 characters

# Gaps on the answer side, before each field that is present.
GAP_BACK: Final = 16  # the divider between front and back
GAP_CODE: Final = 8
GAP_MNEMONIC: Final = 8
GAP_EXCERPT: Final = 12
GAP_SOURCE: Final = 4

FIELDS: Final = ("front", "back", "code", "mnemonic", "excerpt", "source")
"""The answer side's fields (a tie names the earlier one).

Top to bottom as shown, but for the mnemonic, which is drawn above the front.
"""
TOO_TALL: Final = "too tall for a phone"
DISPLAY_LINES: Final = 2  # a $$...$$ line: a display fraction stands two lines tall
"""Every refusal reads ``too tall for a phone: <field>``."""

# What every card-writing model call is told (draft, repair, split, redraft).
CODE_RULE: Final = (
    f"at most {CODE_MAX_LINES} lines of at most {CODE_MAX_CHARS} characters "
    "each, as a phone shows 40 monospace characters per line and never "
    "wraps: short names, the signature split over two lines, only the key "
    "loop, no comment beyond what the card asks, never a remark such as "
    "'next-greater is the mirror image'; when the idea needs more, write two "
    "cards: the setup, then the core loop"
)
# Sizes in characters (code: lines) a drafter can aim at. Word-like text
# at all of these sizes at once fits in nearly every case; the test pins it
# (tests/test_card_fit.py). Greedy wrapping wastes part of each line, so
# they sit well under characters-per-line times lines.
SIZE_FRONT: Final = 70  # 3 lines of 28
SIZE_BACK: Final = 120  # 4 lines of 38, beside SIZE_CODE lines of code
SIZE_BACK_ALONE: Final = 220  # the back of a card with no code
SIZE_BACK_LONG_CODE: Final = 30  # the back beside 10 lines of code
SIZE_CODE: Final = 6
SIZE_MNEMONIC: Final = 36
SIZE_EXCERPT: Final = 70
PAGE_RULE: Final = (
    "The whole card (front, back, code, mnemonic, excerpt and source) must "
    "fit ONE phone page: keep the front, back and excerpt brief. A card that "
    f"does not is refused as `{TOO_TALL}: <field>`, naming the field that "
    "takes the most room; shorten that field (or split the idea into two "
    "cards). "
    "Sizes that fit, in characters as shown (in $...$ math each command "
    f"counts one character, braces and ^ _ none): front {SIZE_FRONT}, "
    f"back {SIZE_BACK}, code {SIZE_CODE} lines, "
    f"mnemonic {SIZE_MNEMONIC}, excerpt {SIZE_EXCERPT}. With no code the back "
    f"may run to {SIZE_BACK_ALONE}; beside {CODE_MAX_LINES} lines of code it "
    f"gets only {SIZE_BACK_LONG_CODE}."
)


def lines(text: str, per_line: int) -> int:
    r"""Lines ``text`` takes, wrapped greedily at ``per_line`` characters.

    Each ``\\n`` starts a paragraph; an empty one is one line. Words join
    with one space; a word longer than a line takes ``ceil(len / per_line)``
    whole lines of its own.
    """
    total = 0
    for paragraph in text.split("\n"):
        used, count = 0, 0
        for word in paragraph.split():
            if len(word) > per_line:
                count += (used > 0) + math.ceil(len(word) / per_line)
                used = 0
            elif used and used + 1 + len(word) <= per_line:
                used += 1 + len(word)
            else:
                count += used > 0
                used = len(word)
        total += max(count + (used > 0), 1)
    return total


def code_lines(code: str) -> list[str]:
    """The code block's lines as shown (trailing whitespace dropped, tabs 4)."""
    trimmed = code.rstrip()
    return trimmed.replace("\t", " " * TAB_CHARS).split("\n") if trimmed else []


def code_ok(code: str) -> bool:
    """Whether ``code`` keeps the hard limit: <= 10 lines of <= 40 characters."""
    shown = code_lines(code)
    return len(shown) <= CODE_MAX_LINES and all(
        len(line) <= CODE_MAX_CHARS for line in shown
    )


@dataclass(frozen=True)
class Measure:
    """A card's answer side: each present field's height and the gaps."""

    heights: dict[str, int]  # field -> dp (absent fields left out)
    gaps: int
    code_ok: bool

    @property
    def height(self) -> int:
        """The answer side's total height in dp."""
        return sum(self.heights.values()) + self.gaps

    @property
    def fits(self) -> bool:
        """Whether the card shows whole on one phone page."""
        return self.code_ok and self.height <= BUDGET

    @property
    def error(self) -> str | None:
        """``too tall for a phone: <field>``, or None when the card fits.

        A broken code limit names ``code``; otherwise the field that
        contributes the most height (a tie: the one shown first).
        """
        if self.fits:
            return None
        tallest = max(self.heights, key=lambda name: self.heights[name])
        return f"{TOO_TALL}: {'code' if not self.code_ok else tallest}"


def text_height(text: str, style: tuple[int, int]) -> int:
    """``text``'s height in dp in ``style`` (line height, characters per line)."""
    height, per_line = style
    return lines(text, per_line) * height


def shown_lines(text: str, per_line: int) -> int:
    """:func:`lines` of card text as the app draws its LaTeX.

    Inline ``$...$`` math is one word of ``math_parts.shown`` characters (a
    drawn formula never breaks); each ``$$...$$`` line counts
    :data:`DISPLAY_LINES` lines, and the text around it is wrapped on its
    own. Text without math counts exactly as :func:`lines`.
    """
    runs = math_parts.parts(text)
    if not any(p.tex for p in runs):
        return lines(text, per_line)
    blocks: list[str] = [""]
    display = 0
    for part in runs:
        if part.display:
            display += DISPLAY_LINES
            blocks.append("")
        else:
            blocks[-1] += math_parts.shown(part.text) if part.tex else part.text
    if display == 0:
        return lines(blocks[0], per_line)
    return display + sum(lines(b.strip(), per_line) for b in blocks if b.strip())


def _text(value: str, style: tuple[int, int]) -> int:
    """A card field's height in dp, its math drawn (:func:`shown_lines`)."""
    height, per_line = style
    return shown_lines(value, per_line) * height


def _height(name: str, value: str) -> int:
    """One present field's height in dp."""
    if name == "front":
        return _text(value, FRONT_STYLE)
    if name == "back":
        return _text(value, BACK_STYLE)
    if name == "code":
        return len(code_lines(value)) * CODE_LINE + CODE_PAD
    if name == "mnemonic":
        return _text(value, SMALL_STYLE)
    if name == "excerpt":
        return _text(f'"{value}"', SMALL_STYLE)
    return SOURCE_LINE


_GAPS: Final = {
    "front": 0,
    "back": GAP_BACK,
    "code": GAP_CODE,
    "mnemonic": GAP_MNEMONIC,
    "excerpt": GAP_EXCERPT,
    "source": GAP_SOURCE,
}


def measure(card: Mapping[str, object]) -> Measure:
    """The answer side of ``card`` (field name -> text; missing or blank: absent).

    Keys other than :data:`FIELDS` are ignored, so a stored card's JSON
    object (or ``dataclasses.asdict`` of one) can be passed as it is.
    """
    given = {k: v for k in FIELDS if isinstance(v := card.get(k), str) and v.strip()}
    heights = {k: _height(k, v) for k, v in given.items()}
    return Measure(
        heights, sum(_GAPS[k] for k in heights), code_ok(given.get("code", ""))
    )


def problem(card: Mapping[str, object]) -> str | None:
    """``too tall for a phone: <field>``, or None when ``card`` fits."""
    return measure(card).error


def detail(card: Mapping[str, object]) -> str:
    """What to shorten, for a redraft prompt ('' when ``card`` fits).

    The refusal itself stays ``too tall for a phone: <field>``; this names
    the code lines over the limit and each field's share of the page.
    """
    found = measure(card)
    if found.fits:
        return ""
    said: list[str] = []
    code = card.get("code")
    shown = code_lines(code) if isinstance(code, str) else []
    if len(shown) > CODE_MAX_LINES:
        said.append(f"code has {len(shown)} lines, at most {CODE_MAX_LINES}")
    said += [
        f"code line {n} has {len(line)} characters, at most {CODE_MAX_CHARS}: "
        f"{line.strip()!r}"
        for n, line in enumerate(shown, 1)
        if len(line) > CODE_MAX_CHARS
    ]
    if found.height > BUDGET:
        parts = ", ".join(f"{k} {v}" for k, v in found.heights.items())
        said.append(f"the card is {found.height} dp tall, at most {BUDGET} ({parts})")
    return "; ".join(said)
