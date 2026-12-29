# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A ``figure``: a graph, chart or geometric drawing the app draws itself.

kuhy, 2026-12-29: "figure out a way for tutor to be able to draw graphs,
charts, geometrical shapes ... interactive ones". The model writes a small
closed spec (``DOCS-contract-session.md`` "figure"), never markup or code: a
window, items (curves, points, arrows, bars) and up to four sliders whose names
may stand in any coordinate. :func:`check` keeps what can be drawn and says
what is wrong with the rest, in words that go back to the tutor.
"""

from __future__ import annotations

from collections.abc import Mapping
from dataclasses import dataclass, field
import logging
import math
import re
from typing import Any, Final

from tutor import figure_expr

MAX_ITEMS: Final = 40
MAX_POINTS: Final = 60
MAX_PARAMS: Final = 4
MAX_TITLE: Final = 200
MAX_LABEL: Final = 80
SAMPLES: Final = 16
COLORS: Final = ("blue", "red", "green", "orange", "purple", "teal", "grey")
# kind -> how many points ``at`` holds, fewest and most.
KINDS: Final[Mapping[str, tuple[int, int]]] = {
    "plot": (0, 0),
    "path": (0, 0),
    "point": (1, MAX_POINTS),
    "line": (2, MAX_POINTS),
    "arrow": (2, 2),
    "polygon": (3, MAX_POINTS),
    "circle": (1, 1),
    "angle": (3, 3),
    "text": (1, 1),
    "bar": (1, MAX_POINTS),
}
# The curves: kind -> the name its expressions run over.
CURVES: Final[Mapping[str, str]] = {"plot": "x", "path": "t"}
_NAME: Final = re.compile(r"[A-Za-z_]\w{0,19}", re.ASCII)
_logger = logging.getLogger(__name__)

_STR: Final = {"type": "string"}
_NUM: Final = {"type": "number"}
_BOOL: Final = {"type": "boolean"}
_COORD: Final = {"anyOf": [_NUM, _STR]}
_RANGE: Final = {"type": "array", "items": _NUM}
_ITEM: Final = {
    "type": "object",
    "properties": {
        "kind": {"type": "string", "enum": list(KINDS)},
        "at": {"type": "array", "items": {"type": "array", "items": _COORD}},
        "expr": _STR,
        "expr_y": _STR,
        "from": _COORD,
        "to": _COORD,
        "r": _COORD,
        "label": _STR,
        "color": {"type": "string", "enum": list(COLORS)},
        "dashed": _BOOL,
        "fill": _BOOL,
    },
    "required": ["kind"],
    "additionalProperties": False,
}
_PARAM: Final = {
    "type": "object",
    "properties": {
        "name": _STR,
        "label": _STR,
        "min": _NUM,
        "max": _NUM,
        "value": _NUM,
    },
    "required": ["name", "min", "max", "value"],
    "additionalProperties": False,
}
SCHEMA: Final = {
    "type": "object",
    "properties": {
        "title": _STR,
        "x": _RANGE,
        "y": _RANGE,
        "axes": _BOOL,
        "equal": _BOOL,
        "params": {"type": "array", "items": _PARAM},
        "items": {"type": "array", "items": _ITEM},
    },
    "required": ["title", "x", "y", "axes", "equal", "params", "items"],
    "additionalProperties": False,
}


class FigureError(ValueError):
    """What cannot be drawn, and why; the text goes back to the tutor."""


@dataclass
class _Frame:
    """The window and the sliders' first values, which every item is tried at."""

    x: tuple[float, float]
    y: tuple[float, float]
    env: dict[str, float] = field(default_factory=dict)

    def misses(self, spots: list[tuple[float, float]]) -> bool:
        """Whether the box around ``spots`` lies wholly outside the window."""
        return any(
            max(s[axis] for s in spots) < low or min(s[axis] for s in spots) > high
            for axis, (low, high) in enumerate((self.x, self.y))
        )


def _number(raw: object, what: str) -> float:
    if isinstance(raw, bool) or not isinstance(raw, int | float):
        msg = f"{what} must be a number"
        raise FigureError(msg)
    if not math.isfinite(raw):
        msg = f"{what} must be finite"
        raise FigureError(msg)
    return raw


def _range(raw: object, what: str) -> tuple[float, float]:
    if not isinstance(raw, list) or len(raw) != 2:
        msg = f"{what} must be [min, max]"
        raise FigureError(msg)
    low, high = (_number(v, what) for v in raw)
    if low >= high:
        msg = f"{what}: min must be below max"
        raise FigureError(msg)
    return low, high


def _words(raw: object, limit: int) -> str:
    """One line of plain text: a label is painted, so LaTeX's ``$$`` goes."""
    text = str(raw or "").replace("\\n", " ").replace("$", "")
    return " ".join(text.split())[:limit]


def _param(raw: object) -> dict[str, Any]:
    if not isinstance(raw, dict):
        msg = "a slider must be an object"
        raise FigureError(msg)
    name = str(raw.get("name") or "")
    if not _NAME.fullmatch(name) or name in {
        *CURVES.values(),
        *figure_expr.FUNCTIONS,
    }:
        msg = f"slider name {name!r} is not usable (letters, not x, t or a function)"
        raise FigureError(msg)
    low, high = _range([raw.get("min"), raw.get("max")], f"slider {name}")
    value = min(max(_number(raw.get("value", low), f"slider {name}"), low), high)
    label = _words(raw.get("label"), MAX_LABEL) or name
    return {"name": name, "label": label, "min": low, "max": high, "value": value}


def _run(raw: object, names: set[str]) -> figure_expr.Expr:
    """A coordinate or a curve: a number, or an expression of ``names``."""
    if isinstance(raw, str):
        try:
            return figure_expr.parse(raw, names)
        except figure_expr.ExprError as err:
            raise FigureError(str(err)) from err
    value = float(_number(raw, "a coordinate"))
    return lambda _env: value


def _spots(item: dict[str, Any], frame: _Frame) -> list[tuple[float, float]]:
    """Points the item covers at the sliders' first values, to try it out."""

    def at(raw: object) -> float:
        value = _run(raw, set(frame.env))(frame.env)
        if math.isnan(value):
            msg = f"{raw!r} has no value at the sliders' first values"
            raise FigureError(msg)
        return value

    kind = item["kind"]
    if kind in CURVES:
        return _curve(item, frame, at(item["from"]), at(item["to"]))
    spots = [(at(x), at(y)) for x, y in item["at"]]
    if kind == "circle":
        (x, y), r = spots[0], at(item["r"])
        spots = [(x - r, y - r), (x + r, y + r)]
    if kind == "bar":
        spots += [(x, 0.0) for x, _ in spots]
    return spots


def _curve(
    item: dict[str, Any], frame: _Frame, low: float, high: float
) -> list[tuple[float, float]]:
    over = CURVES[item["kind"]]
    names = {over, *frame.env}
    run, other = _run(item["expr"], names), _run(item.get("expr_y", 0), names)
    spots = []
    for step in range(SAMPLES + 1):
        # Off the round values, where 1/x and log(x) are most often undefined.
        value = low + (high - low) * (step + 0.5) / (SAMPLES + 1)
        env = {**frame.env, over: value}
        first = run(env)
        spot = (value, first) if over == "x" else (first, other(env))
        if not math.isnan(sum(spot)):
            spots.append(spot)
    if not spots:
        msg = f"{item['expr']!r} has no value between {low:g} and {high:g}"
        raise FigureError(msg)
    return spots


def _points(raw: object, kind: str) -> list[list[Any]]:
    low, high = KINDS[kind]
    points = raw if isinstance(raw, list) else []
    if not low <= len(points) <= high:
        many = f"{low}" if low == high else f"{low} to {high}"
        msg = f"`at` needs {many} [x, y] point(s), got {len(points)}"
        raise FigureError(msg)
    for point in points:
        if not isinstance(point, list) or len(point) != 2:
            msg = "each point of `at` must be [x, y]"
            raise FigureError(msg)
    return points


def _item(raw: object, frame: _Frame) -> dict[str, Any]:
    """The item as the app gets it: only the fields its kind uses."""
    kind = raw.get("kind") if isinstance(raw, dict) else None
    if not isinstance(raw, dict) or kind not in KINDS:
        msg = f"unknown kind {kind!r}"
        raise FigureError(msg)
    item: dict[str, Any] = {"kind": kind}
    if kind in CURVES:
        if not str(raw.get("expr") or "").strip():
            msg = "`expr` is missing"
            raise FigureError(msg)
        item["expr"] = str(raw["expr"])
        if kind == "path":
            item["expr_y"] = str(raw.get("expr_y") or "0")
        ends = frame.x if kind == "plot" else (0, 1)
        item["from"], item["to"] = raw.get("from", ends[0]), raw.get("to", ends[1])
    else:
        item["at"] = _points(raw.get("at"), kind)
    if kind == "circle":
        item["r"] = raw.get("r", 1)
    if label := _words(raw.get("label"), MAX_LABEL):
        item["label"] = label
    elif kind == "text":
        msg = "a text needs a `label`"
        raise FigureError(msg)
    if raw.get("color") in COLORS:
        item["color"] = raw["color"]
    item.update({flag: True for flag in ("dashed", "fill") if raw.get(flag) is True})
    return item


def _each(raw: object, limit: int, what: str, bad: list[str]) -> list[object]:
    found = raw if isinstance(raw, list) else []
    if len(found) > limit:
        bad.append(f"only the first {limit} {what} were kept")
    return found[:limit]


def _build(raw: dict[str, Any], bad: list[str]) -> dict[str, Any]:
    frame = _Frame(_range(raw.get("x"), "x"), _range(raw.get("y"), "y"))
    params = [_param(p) for p in _each(raw.get("params"), MAX_PARAMS, "sliders", bad)]
    frame.env = {p["name"]: p["value"] for p in params}
    items = []
    for number, entry in enumerate(_each(raw.get("items"), MAX_ITEMS, "items", bad), 1):
        try:
            item = _item(entry, frame)
            if frame.misses(_spots(item, frame)):
                bad.append(f"item {number} ({item['kind']}) lies outside the window")
        except FigureError as err:
            _logger.warning("figure item %d dropped: %s", number, err)
            bad.append(f"item {number} left out: {err}")
        else:
            items.append(item)
    if not items:
        msg = "; ".join(["no item to draw", *bad])
        raise FigureError(msg)
    return {
        "title": _words(raw.get("title"), MAX_TITLE),
        "x": list(frame.x),
        "y": list(frame.y),
        **{flag: True for flag in ("axes", "equal") if raw.get(flag) is True},
        **({"params": params} if params else {}),
        "items": items,
    }


def check(raw: object) -> tuple[dict[str, Any] | None, list[str]]:
    """The figure to draw (``None``: none, or not drawable) and what was wrong."""
    if not isinstance(raw, dict):
        return None, []
    bad: list[str] = []
    try:
        return _build(raw, bad), bad
    except FigureError as err:
        _logger.warning("figure rejected: %s", err)
        return None, [f"rejected: {err}"]


def on_page(raw: object) -> dict[str, Any]:
    """The ``figure`` entry of a page message or a card: absent when none."""
    found, _ = check(raw)
    return {} if found is None else {"figure": found}
