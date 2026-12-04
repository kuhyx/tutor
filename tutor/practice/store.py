# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A practice task's state: ``<data>/practice/<practice_id>.json`` (PC-only).

Every file is the worker's own; a file that is not a JSON object is skipped
as if absent (and logged), never raised, so one bad file cannot wedge Open.
"""

from __future__ import annotations

import json
import logging
import secrets
from typing import TYPE_CHECKING, Any, Final

from tutor.store import data_dir

if TYPE_CHECKING:
    from pathlib import Path

_logger = logging.getLogger(__name__)
type State = dict[str, Any]
KINDS: Final = ("scenario", "own_code", "lab")
KEEP_THREAD: Final = 40
OPEN: Final = "open"
PASSED: Final = "passed"
SKIPPED: Final = "skipped"


def folder() -> Path:
    """Where the tasks live."""
    return data_dir() / "practice"


def new_id() -> str:
    """A fresh 12-hex ``practice_id``."""
    return secrets.token_hex(6)


def load(pid: str) -> State | None:
    """The stored task, ``None`` when there is none (or it is not an object)."""
    path = folder() / f"{pid}.json"
    if not path.is_file():
        return None
    try:
        state = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as err:
        _logger.warning("practice task %s unreadable, skipped: %s", pid, err)
        return None
    if not isinstance(state, dict):
        _logger.warning("practice task %s is not an object, skipped", pid)
        return None
    return state


def save(pid: str, state: State, now_ms: int) -> None:
    """Write ``state`` atomically, the thread cut to its newest entries."""
    state["thread"] = state["thread"][-KEEP_THREAD:]
    state["updated_ms"] = now_ms
    path = folder() / f"{pid}.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(state), encoding="utf-8")
    tmp.replace(path)


def every() -> list[tuple[str, State]]:
    """Every readable task as ``(practice_id, state)``, oldest first."""
    found = []
    paths = sorted(folder().glob("*.json")) if folder().is_dir() else []
    for path in paths:
        state = load(path.stem)
        if state is not None:
            found.append((path.stem, state))
    found.sort(key=lambda item: item[1].get("created_ms", 0))
    return found


def open_task(subject: str, module: str, kind: str) -> tuple[str, State] | None:
    """The newest ``open`` task of (subject, module, kind), if any."""
    matches = [
        (pid, s)
        for pid, s in every()
        if (s.get("subject"), s.get("module"), s.get("kind"), s.get("status"))
        == (subject, module, kind, OPEN)
    ]
    return matches[-1] if matches else None


def passed(subject: str, module: str) -> int:
    """How many tasks of the module kuhy passed, every kind."""
    return sum(
        1
        for _, s in every()
        if (s.get("subject"), s.get("module"), s.get("status"))
        == (subject, module, PASSED)
    )
