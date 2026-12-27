# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``phone_sessions.json``: which sessions came from a phone, and which owe pay.

``{sid: {"dev": <device>, "due": bool}}`` beside the ``sessions`` folder. Only
a helper: what was taken in is what the transcript holds
(:func:`tutor.phone_credit.phone_mark`), and the take-in writes an entry anew
from it when it is missing.
"""

from __future__ import annotations

import json
import logging
from typing import TYPE_CHECKING, Any, Final

if TYPE_CHECKING:
    from pathlib import Path

NAME: Final = "phone_sessions.json"
_logger = logging.getLogger(__name__)


def read(sessions_dir: Path) -> dict[str, dict[str, Any]]:
    """The index of ``sessions_dir`` (empty when there is none)."""
    path = sessions_dir.parent / NAME
    if not path.is_file():
        return {}
    try:
        found = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as err:
        _logger.warning("%s unreadable, made anew: %s", path, err)
        return {}
    return found if isinstance(found, dict) else {}


def write(sessions_dir: Path, sid: str, dev: str, *, due: bool) -> None:
    """Set ``sid``'s entry (atomic; one writer: the take-in)."""
    path = sessions_dir.parent / NAME
    now = read(sessions_dir)
    if now.get(sid) == (entry := {"dev": dev, "due": due}):
        return
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps({**now, sid: entry}, indent=1), encoding="utf-8")
    tmp.replace(path)


def newest(sessions_dir: Path, dev: str) -> str:
    """The id of ``dev``'s newest session (``""``: none known)."""
    return max(
        (s for s, e in read(sessions_dir).items() if e["dev"] == dev), default=""
    )
