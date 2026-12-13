# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Crops the tutor asks for on a Commons picture it has looked at.

In the picture-check reply a kept picture is either its number (``"1"``,
shown whole) or ``{"picture": "1", "crop": [left, top, right, bottom]}``,
the part to show as percent of the picture's width and height. The crop
travels with the picture as fractions (``IMG.crop``, DOCS-contract-session);
the client shows only that part, with a crop mark by the attribution.
Nothing is re-encoded: the Commons thumbnail is loaded as before.
"""

from __future__ import annotations

from typing import Final

Box = tuple[float, float, float, float]

# The smallest crop side, as a fraction: a sliver is a misread coordinate.
MIN_SIDE: Final = 0.1
# A crop keeping this much of both sides is the whole picture.
WHOLE: Final = 0.98
SIDES: Final = 4  # left, top, right, bottom

SCHEMA: Final = {
    "type": "object",
    "properties": {
        "picture": {"type": "string"},
        "crop": {"type": "array", "items": {"type": "number"}},
    },
    "required": ["picture", "crop"],
    "additionalProperties": False,
}


def box(raw: object, scale: float) -> Box | None:
    """``[left, top, right, bottom]`` in units of ``scale`` as fractions, or None.

    None for anything that is not four numbers inside the picture with a
    side of at least :data:`MIN_SIDE`, and for a crop that keeps (almost)
    all of it: the picture is then shown whole.
    """
    if not isinstance(raw, (list, tuple)) or len(raw) != SIDES:
        return None
    if not all(isinstance(v, (int, float)) and not isinstance(v, bool) for v in raw):
        return None
    left, top, right, bottom = (float(v) / scale for v in raw)
    if not (0 <= left < right <= 1 and 0 <= top < bottom <= 1):
        return None
    width, height = right - left, bottom - top
    if min(width, height) < MIN_SIDE or min(width, height) >= WHOLE:
        return None
    return (round(left, 4), round(top, 4), round(right, 4), round(bottom, 4))


def requested(raw: object) -> dict[str, Box]:
    """The crops a picture-check reply's ``images`` asks for, by picture number."""
    found: dict[str, Box] = {}
    for item in raw if isinstance(raw, (list, tuple)) else ():
        if not isinstance(item, dict) or "picture" not in item:
            continue
        number = "".join(c for c in str(item["picture"]) if c.isdigit())
        part = box(item.get("crop"), 100.0)
        if number and part is not None:
            found.setdefault(number, part)
    return found
