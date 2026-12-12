# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Card text split into words and math as the app draws it (math_text_test.dart)."""

from __future__ import annotations

import pytest

from tutor import card_fit
from tutor.math_parts import Part, parts, shown


def test_splits_words_inline_and_display_math() -> None:
    assert parts(r"Prove that $p \mid ab$ implies:$$p \mid a$$done") == [
        Part("Prove that "),
        Part(r"p \mid ab", tex=True),
        Part(" implies:"),
        Part(r"p \mid a", tex=True, display=True),
        Part("done"),
    ]


@pytest.mark.parametrize(
    "text",
    [
        r"It costs $5 or $10.",
        r"a $ b $ c",
        r"\$x\$ is literal",
        r"no close $x",
        r"empty $$$$",
    ],
)
def test_prices_spaced_dollars_and_escapes_stay_words(text: str) -> None:
    assert not any(p.tex for p in parts(text))


def test_an_escaped_dollar_is_a_dollar_or_tex() -> None:
    assert parts(r"\$5") == [Part("$5")]
    assert parts(r"$a\$b$") == [Part(r"a\$b", tex=True)]


@pytest.mark.parametrize(
    ("tex", "width"),
    [
        (r"\frac{a}{b}", "ab"),
        (r"\cos\theta", "xx"),
        (r"\left( x \right)", "(x)"),
        (r"\operatorname{sim}(a, b)", "sim(a,b)"),
        (r"a \, b", "ab"),
        (r"\{x\}", "xxx"),
        (r"x^{2}_{i}", "x2i"),
        (r"\,", "x"),  # never narrower than one character
    ],
)
def test_math_counts_as_it_draws(tex: str, width: str) -> None:
    assert shown(tex) == width


def test_text_without_math_wraps_as_before() -> None:
    text = "A plain card back\n\nwith an empty paragraph and $5 prices"
    assert card_fit.shown_lines(text, 28) == card_fit.lines(text, 28)


def test_display_math_takes_two_lines_of_its_own() -> None:
    assert card_fit.shown_lines("$$x$$", 28) == card_fit.DISPLAY_LINES
    assert card_fit.shown_lines("Before:$$x$$after", 28) == 2 + card_fit.DISPLAY_LINES
