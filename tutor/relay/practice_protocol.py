# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Request fields of the ``practice_*`` kinds (``DOCS-contract-practice.md``).

Shape checks only; whether the module, the task or the repo exists is the
handler's. The id field is ``practice_id``, never ``session``.
"""

from __future__ import annotations

import re
from typing import TYPE_CHECKING, Final

from tutor.curriculum.ids import valid_id
from tutor.practice.store import KINDS
from tutor.relay.lc_protocol import MAX_TEXT

if TYPE_CHECKING:
    from collections.abc import Callable

_PRACTICE_ID: Final = re.compile(r"[0-9a-f]{12}", re.ASCII)
_REPO: Final = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,99}", re.ASCII)
_COMMIT: Final = re.compile(r"[0-9a-f]{7,40}", re.ASCII)
MAX_PATH: Final = 400


def _id(value: object) -> str:
    if valid_id(value):
        return str(value)
    raise ValueError


def _kind(value: object) -> str:
    if value in KINDS:
        return str(value)
    raise ValueError


def _repo(value: object) -> str:
    if isinstance(value, str) and _REPO.fullmatch(value):
        return value
    raise ValueError


def _opt_repo(value: object) -> str | None:
    return None if value is None else _repo(value)


def _new(value: object) -> bool:
    if value is None or isinstance(value, bool):
        return bool(value)
    raise ValueError


def _practice_id(value: object) -> str:
    if isinstance(value, str) and _PRACTICE_ID.fullmatch(value):
        return value
    raise ValueError


def _text(value: object) -> str:
    if isinstance(value, str) and value.strip() and len(value) <= MAX_TEXT:
        return value
    raise ValueError


def _path(value: object) -> str:
    if not isinstance(value, str) or not value or len(value) > MAX_PATH:
        raise ValueError
    if value.startswith("/") or ".." in value.split("/"):
        raise ValueError
    return value


def _attach(value: object) -> dict[str, str] | None:
    """Absent, ``{"repo","path"}`` or ``{"repo","commit"}``; nothing else."""
    if value is None:
        return None
    if not isinstance(value, dict) or set(value) not in (
        {"repo", "path"},
        {"repo", "commit"},
    ):
        raise ValueError
    found = {"repo": _repo(value["repo"])}
    if "path" in value:
        found["path"] = _path(value["path"])
    elif isinstance(value["commit"], str) and _COMMIT.fullmatch(value["commit"]):
        found["commit"] = value["commit"]
    else:
        raise ValueError
    return found


FIELDS: Final[dict[str, dict[str, Callable[[object], object]]]] = {
    "practice_open": {
        "subject": _id,
        "module": _id,
        "kind": _kind,
        "repo": _opt_repo,
        "new": _new,
    },
    "practice_turn": {"practice_id": _practice_id, "text": _text, "attach": _attach},
    "practice_run": {"practice_id": _practice_id, "code": _text},
}
