# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The drill page's height estimate (``drill_fit``) and its golden vector."""

from __future__ import annotations

import json
from pathlib import Path

from tutor import drill_fit

_VECTORS = Path(__file__).resolve().parents[2] / "contract" / "card_fit.json"


def test_budgets_follow_the_phone() -> None:
    assert drill_fit.ROOM == 532
    assert drill_fit.QUESTION_BUDGET == 452


def test_option_heights() -> None:
    assert drill_fit.option_height("one line") == 8 + 48
    assert drill_fit.option_height("a\nb") == 8 + 56
    assert drill_fit.option_height("a\nb\nc") == 8 + 76
    assert drill_fit.question_height("f", "a", []) == 31 + 24 + 56


def test_the_largest_drill_question_fits_and_one_more_line_does_not() -> None:
    q = json.loads(_VECTORS.read_text())["drill"]
    front, right, wrong = q["front"], q["right"], q["wrong"]
    assert drill_fit.question_height(front, right, wrong) == q["question_height"]
    assert drill_fit.fits(front, right, wrong)
    assert not drill_fit.fits(front + "\nmore", right, wrong)
    assert not drill_fit.fits(front, right, [*wrong[:-1], wrong[-1] + "\nmore"])
