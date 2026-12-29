# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A figure's spec: what the app may draw, and what the tutor hears back."""

from __future__ import annotations

from typing import Any

import pytest

from tutor import figure

WINDOW = {"title": "T", "x": [0, 10], "y": [0, 10], "axes": True, "equal": False}


def fig(*items: object, **more: Any) -> dict[str, Any]:
    return {**WINDOW, "params": [], "items": list(items), **more}


DOT = {"kind": "point", "at": [[1, 2]]}
SLIDER = {"name": "k", "label": "exponent $k$", "min": 1, "max": 5, "value": 9}


def test_a_figure_keeps_only_what_each_item_uses() -> None:
    raw = fig(
        {"kind": "plot", "expr": "pow(x, k)", "color": "red", "dashed": True, "r": 3},
        {"kind": "path", "expr": "5 + cos(t)", "expr_y": "5 + sin(t)", "to": "tau"},
        {"kind": "path", "expr": "t", "color": "pink"},
        {"kind": "circle", "at": [["k", 5]], "fill": True, "expr": ""},
        {"kind": "bar", "at": [[1, 3]], "label": " a\\nb "},
        params=[SLIDER],
        equal=True,
        title="$$x^k$$",
    )
    assert figure.check(raw) == (
        {
            "title": "x^k",
            "x": [0, 10],
            "y": [0, 10],
            "axes": True,
            "equal": True,
            "params": [
                {"name": "k", "label": "exponent k", "min": 1, "max": 5, "value": 5}
            ],
            "items": [
                {
                    "kind": "plot",
                    "expr": "pow(x, k)",
                    "from": 0,
                    "to": 10,
                    "color": "red",
                    "dashed": True,
                },
                {
                    "kind": "path",
                    "expr": "5 + cos(t)",
                    "expr_y": "5 + sin(t)",
                    "from": 0,
                    "to": "tau",
                },
                {"kind": "path", "expr": "t", "expr_y": "0", "from": 0, "to": 1},
                {"kind": "circle", "at": [["k", 5]], "r": 1, "fill": True},
                {"kind": "bar", "at": [[1, 3]], "label": "a b"},
            ],
        },
        [],
    )


@pytest.mark.parametrize(
    ("item", "why"),
    [
        ("dot", "unknown kind None"),
        ({"kind": "blob"}, "unknown kind 'blob'"),
        ({"kind": "plot"}, "`expr` is missing"),
        ({"kind": "plot", "expr": "x x"}, "unexpected 'x'"),
        ({"kind": "plot", "expr": "sqrt(-1 - x)"}, "no value between 0 and 10"),
        ({"kind": "text", "at": [[1, 1]]}, "needs a `label`"),
        ({"kind": "arrow", "at": [[1, 1]]}, "needs 2 [x, y] point(s), got 1"),
        ({"kind": "line"}, "needs 2 to 60 [x, y] point(s), got 0"),
        ({"kind": "point", "at": [1, 2]}, "must be [x, y]"),
        ({"kind": "point", "at": [[1, None]]}, "must be a number"),
        ({"kind": "point", "at": [[1, "1/0"]]}, "no value at the sliders'"),
    ],
)
def test_a_bad_item_is_left_out_and_named(item: object, why: str) -> None:
    drawn, bad = figure.check(fig(DOT, item))
    assert drawn is not None
    assert drawn["items"] == [DOT]
    assert len(bad) == 1
    assert bad[0].startswith("item 2 left out: ")
    assert why in bad[0]


@pytest.mark.parametrize(
    ("raw", "why"),
    [
        (fig(), "no item to draw"),
        (fig({"kind": "plot"}), "`expr` is missing"),
        (fig(DOT, x=[0]), "x must be [min, max]"),
        (fig(DOT, y=[1, 1]), "min must be below max"),
        (fig(DOT, y=[0, float("inf")]), "must be finite"),
        (fig(DOT, x=[False, 1]), "must be a number"),
        (fig(DOT, params=["k"]), "must be an object"),
        (fig(DOT, params=[{**SLIDER, "name": "x"}]), "'x' is not usable"),
        (fig(DOT, params=[{**SLIDER, "name": "a b"}]), "'a b' is not usable"),
    ],
)
def test_a_figure_that_cannot_be_drawn_is_rejected(raw: object, why: str) -> None:
    drawn, bad = figure.check(raw)
    assert drawn is None
    assert bad[0].startswith("rejected: ")
    assert why in bad[0]
    assert figure.on_page(raw) == {}


def test_no_figure_is_no_problem() -> None:
    assert figure.check(None) == (None, [])
    assert figure.on_page(None) == {}


def test_what_lies_outside_the_window_is_told_but_drawn() -> None:
    far = {"kind": "point", "at": [[1, 20]]}
    drawn, bad = figure.check(fig(DOT, far))
    assert drawn is not None
    assert drawn["items"] == [DOT, far]
    assert bad == ["item 2 (point) lies outside the window"]


def test_too_many_items_are_cut() -> None:
    drawn, bad = figure.check(fig(*[DOT] * (figure.MAX_ITEMS + 1)))
    assert drawn is not None
    assert len(drawn["items"]) == figure.MAX_ITEMS
    assert bad == ["only the first 40 items were kept"]


def test_a_label_of_a_drawn_figure_reaches_the_page() -> None:
    assert figure.on_page(fig({**DOT, "label": "P"}))["figure"]["items"] == [
        {**DOT, "label": "P"}
    ]
