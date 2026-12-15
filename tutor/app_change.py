# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The tutor's ``app`` requests: a change to the app itself, built by the board.

kuhy, 2026-12-15 (feedback ``...4X9F``): "Make the tutor be able to replace
how app works too", after the tutor had to say it could not move where the
app shows a mnemonic. A ``card_edits`` entry with op ``app`` (``text``: the
change, ``reason``: why) asks for it; the learner's own last message goes
with it verbatim, read from the conversation, never retold by the model.

Each request is one record of the contract report
``$XDG_STATE_HOME/app-errors/tutor-requests.json`` (todoImplementer
``contracts/app-error.schema.json``), kind :data:`KIND`. The board files it as
a ticket on ``kuhyx/tutor`` that starts, ships and deploys itself, like every
other app report (todoImplementer ``DOCS-errors.md``, "request.app"; kuhy chose
this over a Backlog card he starts himself). The record never changes after,
so a shipped request is never reopened. Every request is also kept in
``$TUTOR_DATA/app_requests.jsonl``; a scratch run (``model_fault.live_process``
false: tests, the E2E and slot harnesses) keeps only that and files nothing.
At most :data:`PER_SESSION` requests a session: one more is refused.
"""

from __future__ import annotations

from dataclasses import dataclass
import datetime as dt
import hashlib
import json
import logging
import os
from pathlib import Path
import threading
from typing import Any, Final

from tutor import model_fault
from tutor.curriculum.errors import EDIT_REFUSED, RequestError
from tutor.store import data_dir

OP: Final = "app"
APP: Final = "tutor-requests"
REPO: Final = "kuhyx/tutor"
KIND: Final = "request.app"
PER_SESSION: Final = 3
MAX_TEXT: Final = 1000
MAX_WORDS: Final = 1500
_LOCK: Final = threading.Lock()
_logger = logging.getLogger(__name__)


@dataclass(frozen=True)
class Ask:
    """One ``app`` entry and where it was asked."""

    text: str  # the change
    reason: str  # why, in the tutor's words
    learner: str  # the learner's last message, verbatim
    session: str
    subject: str
    card: str


def board_dir() -> Path:
    """The board's app-errors folder (``$XDG_STATE_HOME``, else ``~/.local/state``)."""
    base = os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local" / "state")
    return Path(base) / "app-errors"


def history_path() -> Path:
    """Every request this data dir made, one JSON line each."""
    return data_dir() / "app_requests.jsonl"


def _flat(text: str, limit: int) -> str:
    return " ".join(text.split())[:limit]


def _history() -> list[dict[str, Any]]:
    path = history_path()
    if not path.is_file():
        return []
    rows = []
    for line in path.read_text(encoding="utf-8").splitlines():
        try:
            rows.append(json.loads(line))
        except ValueError as err:
            _logger.warning("app request history: a line is not JSON: %s", err)
    return rows


def record(req: dict[str, Any]) -> dict[str, Any]:
    """The contract record of one request (``req``: a history row)."""
    detail = (
        f'The learner asked, verbatim: "{req["learner"]}". '
        f"Why (the tutor): {req['reason'] or '-'}. "
        f"Session {req['session']}, card {req['subject']}/{req['card']}."
    )
    return {
        "app": APP,
        "repo": REPO,
        "signature": req["signature"],
        "kind": KIND,
        "message": req["text"],
        "top_frame": None,
        "count": 1,
        "first_seen": req["at"],
        "last_seen": req["at"],
        "build": 0,
        "version_name": None,
        "detail": detail,
        "open": True,
    }


def _publish(req: dict[str, Any], folder: Path) -> None:
    """Add ``req`` to the board's report (kept records stay as they are)."""
    path = folder / f"{APP}.json"
    errors: list[dict[str, Any]] = []
    if path.exists():
        try:
            found = json.loads(path.read_text(encoding="utf-8"))
            errors = [e for e in found.get("errors", []) if isinstance(e, dict)]
        except (OSError, ValueError, AttributeError) as err:
            _logger.warning("%s unreadable, written anew: %s", path, err)
    errors = [e for e in errors if e.get("signature") != req["signature"]]
    errors.append(record(req))
    folder.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".json.tmp")  # not *.json: the board never reads it
    tmp.write_text(json.dumps({"version": 1, "errors": errors}, indent=1), "utf-8")
    tmp.replace(path)


def request(
    ask: Ask, *, now: dt.datetime | None = None, folder: Path | None = None
) -> str:
    """File one app change; returns the notice sentence.

    ``folder``: the board's folder (tests); default :func:`board_dir`, and
    only in a live process. Raises ``RequestError`` (a refusal) when the
    change is empty or the session already made :data:`PER_SESSION`.
    """
    change = _flat(ask.text, MAX_TEXT)
    if not change:
        msg = "app needs `text`: the change to the app, precise and testable"
        raise RequestError(EDIT_REFUSED, msg)
    at = (now or dt.datetime.now(dt.UTC)).isoformat(timespec="seconds")
    digest = hashlib.sha256(f"{ask.session}|{change}".encode()).hexdigest()[:12]
    req = {
        "signature": f"app-{digest}",
        "at": at,
        "text": change,
        "reason": _flat(ask.reason, MAX_TEXT),
        "learner": _flat(ask.learner, MAX_WORDS).replace('"', "'"),
        "session": ask.session,
        "subject": ask.subject,
        "card": ask.card,
    }
    session = ask.session
    with _LOCK:
        rows = _history()
        if any(r.get("signature") == req["signature"] for r in rows):
            return f"App change already requested: {change}"
        if sum(r.get("session") == session for r in rows) >= PER_SESSION:
            msg = f"at most {PER_SESSION} app changes a session; this one was not filed"
            raise RequestError(EDIT_REFUSED, msg)
        target = folder or (board_dir() if model_fault.live_process() else None)
        if target is not None:
            _publish(req, target)
        path = history_path()
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("a", encoding="utf-8") as out:
            out.write(json.dumps({**req, "filed": target is not None}) + "\n")
    return f"App change requested: {change}"
