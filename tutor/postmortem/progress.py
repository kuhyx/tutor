# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""What the running post-mortem is doing, for display: ``postmortems/progress.json``.

The tick (``watch``) used to run in silence: ~11 minutes of one model call,
then card writes, and nothing on any screen until the approval task was filed.
This file is the one place that says so, and the desktop notification is the
push of it. Written at every stage::

    {"version": 1, "state": "running" | "done" | "failed",
     "unit": "prefix-sums", "subject": "...", "rev": 1,
     "stage": "analysing" | "applying" | "saving" | null,
     "started_at": 1795892160.0, "stage_at": ..., "finished_at": null,
     "estimate_s": 660.0, "durations": [640.0, ...], "summary": {...} | null,
     "error": null | "<first 200 chars>"}

``estimate_s`` is the median of the last :data:`KEEP` finished runs
(``durations``), :data:`DEFAULT_ESTIMATE_S` before the first. The file is
**display-only**: unsigned, nothing reads it to decide anything (the guard
ships it in its status snapshot; ``DOCS-contract-postmortem.md``). Every
failure to write or notify is a warning, never a raise: progress must not cost
a post-mortem.

Notifications are opt-in (``TUTOR_NOTIFY=on``, set by ``systemd/tutor.service``),
so tests and the E2E sandboxes never put a bubble on the live display.
"""

from __future__ import annotations

import json
import logging
import os
import statistics
import subprocess
import time
from typing import TYPE_CHECKING, Any, Final

from tutor.postmortem import files

if TYPE_CHECKING:
    from collections.abc import Callable

    from tutor.postmortem.evidence import Request

_logger = logging.getLogger(__name__)
NOTIFY_ENV: Final = "TUTOR_NOTIFY"
NOTIFY_SEND: Final = "/usr/bin/notify-send"
DEFAULT_ESTIMATE_S: Final = 660.0  # prefix-sums rev 1, 2026-11-28: 19:56 -> 20:06
KEEP: Final = 5
ERROR_CAP: Final = 200
STAGES: Final = ("analysing", "applying", "saving")

type Notify = Callable[[str, str, str], None]


def send_desktop(summary: str, body: str, urgency: str) -> None:
    """``notify-send``; only when :data:`NOTIFY_ENV` is ``on``."""
    if os.environ.get(NOTIFY_ENV) != "on":
        return
    subprocess.run(
        [NOTIFY_SEND, "-a", "tutor", "-u", urgency, summary, body],
        check=True,
        timeout=10,
        capture_output=True,
    )


notify: Notify = send_desktop
"""Replaced by tests; the real one is :func:`send_desktop`."""


def _notify(summary: str, body: str, urgency: str = "normal") -> None:
    try:
        notify(summary, body, urgency)
    except (OSError, subprocess.SubprocessError) as err:
        _logger.warning("post-mortem notification failed: %s", err)


def read() -> dict[str, Any]:
    """The current file, ``{}`` when missing or unreadable."""
    path = files.progress_path()
    if not path.exists():
        return {}
    try:
        raw = json.loads(path.read_text("utf-8"))
    except (OSError, ValueError) as err:
        _logger.warning("post-mortem progress unreadable, starting over: %s", err)
        return {}
    return raw if isinstance(raw, dict) else {}


def _durations(doc: dict[str, Any]) -> list[float]:
    found = doc.get("durations")
    rows = found if isinstance(found, list) else []
    return [float(d) for d in rows if isinstance(d, int | float) and d > 0][-KEEP:]


def estimate(durations: list[float]) -> float:
    """Seconds the next run should take: the median of the kept durations."""
    return statistics.median(durations) if durations else DEFAULT_ESTIMATE_S


def _write(doc: dict[str, Any]) -> None:
    path = files.progress_path()
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_suffix(".tmp")
        tmp.write_text(json.dumps(doc, sort_keys=True), encoding="utf-8")
        tmp.replace(path)
    except OSError as err:
        _logger.warning("post-mortem progress not written: %s", err)


def _clock(at: float) -> str:
    return time.strftime("%H:%M", time.localtime(at))


def start(found: Request, rev: int, now: float) -> None:
    """A post-mortem of ``found.unit`` began; notify with its ETA."""
    kept = _durations(read())
    guess = estimate(kept)
    _write(
        {
            "version": 1,
            "state": "running",
            "unit": found.unit,
            "subject": found.subject,
            "rev": rev,
            "stage": STAGES[0],
            "started_at": now,
            "stage_at": now,
            "finished_at": None,
            "estimate_s": guess,
            "durations": kept,
            "summary": None,
            "error": None,
        }
    )
    _notify(
        f"Post-mortem {found.unit} started",
        f"Revision {rev}, {len(found.solves)} solves. ETA ~{_clock(now + guess)}"
        f" ({round(guess / 60)} min).",
    )


def stage(name: str, now: float) -> None:
    """The running post-mortem moved to ``name`` (one of :data:`STAGES`)."""
    doc = read()
    if doc.get("state") != "running":
        return
    _write({**doc, "stage": name, "stage_at": now})


def _summary(applied: object) -> dict[str, int]:
    got = applied if isinstance(applied, dict) else {}
    return {
        k: int(v) if isinstance(v, int) else len(v) if isinstance(v, list) else 0
        for k, v in got.items()
        if k in {"added", "edited", "untaught", "suspended", "refused"}
    }


def finish(now: float, *, applied: object = None, error: str | None = None) -> None:
    """The running post-mortem ended; record its duration and notify."""
    doc = read()
    if doc.get("state") != "running":
        return
    began = doc.get("started_at")
    kept = _durations(doc)
    if error is None and isinstance(began, int | float):
        kept = [*kept, max(0.0, now - began)][-KEEP:]
    summary = _summary(applied) if error is None else None
    _write(
        {
            **doc,
            "state": "failed" if error else "done",
            "stage": None,
            "stage_at": now,
            "finished_at": now,
            "durations": kept,
            "estimate_s": estimate(kept),
            "summary": summary,
            "error": None if error is None else error[:ERROR_CAP],
        }
    )
    unit = doc.get("unit")
    if error is not None:
        _notify(f"Post-mortem {unit} failed", error[:ERROR_CAP], "critical")
        return
    changes = ", ".join(f"{v} {k}" for k, v in (summary or {}).items() if v)
    _notify(
        f"Post-mortem {unit} done",
        f"{changes or 'no card changes'}. Next modules wait for your approval"
        f" (todo: Apply post-mortem {unit}).",
    )
