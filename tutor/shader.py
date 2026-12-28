# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A turn's ``shader``: a GLSL fragment shader the app draws in the chat.

kuhy, 2026-12-28: "Can we also make tutor capable of rendering this shape with
an actual shader on a small image?" The source is the model's text, so it is
untrusted: the server only checks its shape and length and passes it on, and
the app hands it to nothing but the graphics driver's shader compiler. What
does not compile is shown there, as the compiler's own words.
"""

from __future__ import annotations

import logging
from typing import Any, Final

MAX_SOURCE: Final = 4000
MAX_TITLE: Final = 200
SCHEMA: Final = {
    "type": "object",
    "properties": {"title": {"type": "string"}, "source": {"type": "string"}},
    "required": ["title", "source"],
    "additionalProperties": False,
}
_logger = logging.getLogger(__name__)


def clean(raw: object) -> dict[str, str] | None:
    """The ``{title, source}`` to show, or ``None`` for none or an unusable one."""
    if not isinstance(raw, dict) or not isinstance(raw.get("source"), str):
        return None
    # A model that escapes twice writes ``\\n``; GLSL has no use for a backslash.
    source = raw["source"].replace("\\n", "\n").replace("\0", "").strip()
    if not source:
        return None
    if len(source) > MAX_SOURCE:
        _logger.warning("shader dropped: %d characters", len(source))
        return None
    return {
        "title": " ".join(str(raw.get("title") or "").split())[:MAX_TITLE],
        "source": source,
    }


def on_page(raw: object) -> dict[str, Any]:
    """The ``shader`` entry of a page message: absent when there is none."""
    found = clean(raw)
    return {} if found is None else {"shader": found}
