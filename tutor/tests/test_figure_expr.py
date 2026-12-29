# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The figure language, held to the vectors the app's parser shares."""

from __future__ import annotations

import json
import math
from pathlib import Path
from typing import Any

import pytest

from tutor import figure_expr

VECTORS = json.loads(
    (Path(__file__).parents[2] / "contract/figure_expr_vectors.json").read_text("utf-8")
)


@pytest.mark.parametrize(("text", "env", "want"), VECTORS["values"])
def test_values(text: str, env: dict[str, Any], want: float | None) -> None:
    got = figure_expr.parse(text, env.keys())(env)
    if want is None:
        assert math.isnan(got)
    else:
        assert got == pytest.approx(want)


@pytest.mark.parametrize("text", VECTORS["errors"])
def test_errors(text: str) -> None:
    with pytest.raises(figure_expr.ExprError):
        figure_expr.parse(text, {"x"})


def test_an_expression_has_limits() -> None:
    with pytest.raises(figure_expr.ExprError, match="at most"):
        figure_expr.parse("1+" * 200 + "1")
    with pytest.raises(figure_expr.ExprError, match="nested"):
        figure_expr.parse("(" * 50 + "1" + ")" * 50)
