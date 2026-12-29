# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A card's ``visual``: one drawing, a ``figure`` or a ``shader``, on one side.

kuhy, 2026-12-29: "be able to put them in cards this will greatly increase
learning process". ``DOCS-contract-card-code.md`` "A card can hold a `visual`".
Stricter than a chat turn's figure, which is drawn without its bad items: a
card is read for months, so a drawing with anything wrong is refused whole.
"""

from __future__ import annotations

import json
from typing import Any, Final

from tutor import figure, shader

SIDES: Final = ("front", "back")
# Beside the card's own budget (``records``). A shader may be as long as in a chat
# (``shader.MAX_SOURCE``): a small path tracer takes 2,000 characters.
MAX_BYTES: Final = {"figure": 3_000, "shader": 5_000}


def size(visual: dict[str, Any]) -> int:
    """The bytes ``visual`` takes in the card's JSON."""
    return len(json.dumps(visual, ensure_ascii=False).encode())


def check(raw: object) -> tuple[dict[str, Any], list[str]]:
    """The drawing to store ({}: none, or refused) and what was wrong with it."""
    if not raw:
        return {}, []
    if not isinstance(raw, dict) or raw.get("side") not in SIDES:
        return {}, ["`side` must be front or back"]
    drawn, bad = figure.check(raw.get("figure"))
    coded = shader.clean(raw.get("shader"))
    if bad:
        return {}, bad
    if (drawn is None) == (coded is None):
        return {}, ["a drawing needs one usable `figure` or `shader`"]
    found: dict[str, Any] = {"side": raw["side"]}
    if drawn is not None:
        found["figure"] = drawn
    else:
        found["shader"] = coded
    most = MAX_BYTES["shader" if drawn is None else "figure"]
    if (many := size(found)) > most:
        return {}, [f"the drawing takes {many} bytes, at most {most}: simpler"]
    return found, []


def section(visual: dict[str, Any] | None) -> str:
    """The card's drawing as the tutor reads it in its prompt ("" for none)."""
    if not visual:
        return ""
    return (
        f"drawing (the learner sees it with the card's {visual['side']}): "
        f"{json.dumps(visual, ensure_ascii=False)}\n"
    )
