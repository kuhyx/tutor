# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Whether a drill question fits ONE page of the phone's drill screen.

The drill shows a card's front and 2-4 option buttons (other cards' backs).
Each card fits the review page (:mod:`tutor.card_fit`), but four backs on
one page may not, so :func:`tutor.distractors.options_for` only offers
options that keep the question page within :data:`QUESTION_BUDGET`
(``DOCS-contract-card-code.md`` §2, "The drill page"). After a pick only the
right option stays (the header marks a wrong pick), then the excerpt, the
source and Next: that is the card's own answer side, which the card budget
bounds. The app's ``drill_layout_test.dart`` renders the largest question
allowed here at 360x640 dp and checks one page with no pager; past the
budget the app shrinks the text (never below 0.8x), then scrolls it.

The estimate is :mod:`tutor.card_fit`'s: greedy wrapping at a fixed number of
characters per line, each line its style's line height, a 15% margin.
"""

from __future__ import annotations

import math
from typing import Final

from tutor.card_fit import (
    MARGIN,
    NAV_BAR,
    PHONE_HEIGHT,
    text_height,
)

# The phone (dp, portrait, text scale 1.0, status bar hidden, nav bar shown).
BODY_PAD_Y: Final = 4  # drill body padding, top and bottom
HEADER: Final = 48  # one row: Claude-out pill, today's minutes, Anki sync
HEADER_GAP: Final = 4
ROOM: Final = PHONE_HEIGHT - NAV_BAR - 2 * BODY_PAD_Y - HEADER - HEADER_GAP  # 532

FRONT_PAD: Final = 12  # the front's card, inner padding on every side
FRONT_STYLE: Final = (31, 28)  # titleLarge (24 dp x 1.27) in a 320 dp card
OPTION_STYLE: Final = (24, 33)  # the button's 16 dp text, 24 dp line, 288 dp wide
OPTION_PAD: Final = 8  # above and below the option's text
OPTION_MIN: Final = 48  # a thumb-sized button
OPTION_GAP: Final = 8  # before each option

QUESTION_BUDGET: Final = math.floor(ROOM * (1 - MARGIN))  # 452


def option_height(text: str) -> int:
    """One option button's height in dp, its gap above included."""
    return OPTION_GAP + max(
        OPTION_MIN, text_height(text, OPTION_STYLE) + 2 * OPTION_PAD
    )


def question_height(front: str, right: str, wrong: list[str]) -> int:
    """The unanswered page: the front's card and every option."""
    card = text_height(front, FRONT_STYLE) + 2 * FRONT_PAD
    return card + sum(option_height(o) for o in [right, *wrong])


def fits(front: str, right: str, wrong: list[str]) -> bool:
    """Whether the question page fits one phone page."""
    return question_height(front, right, wrong) <= QUESTION_BUDGET
