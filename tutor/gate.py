# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``python -m tutor.gate --production --evening``: the tutor's evening gate.

``--day`` (kuhy, 2026-12-19: "tutor should lock before cs2", "tutor gate
should start tutor gate"): the same lock from its own timer
(systemd/tutor-gate.timer, a minute before cs2-guard's times), without the
end control, so its rank 150 holds cs2 (120) back until the credit lands. It
asks nothing on a day without the tutor earner, during the morning carrot or
after tonight's night lockdown.

One rung of the evening chain (gatelock.evening_chain): paid today exits 0 with
no window; otherwise a HARD lock window runs until the credit lands (exit 0) or
kuhy ends the evening (exit 10). No X within 10 s exits 3; ``--day`` waits for
the login instead. Read-only: it never writes the ledger.

Runs under ``/usr/bin/python3``: this module and what it imports are stdlib +
``gatelock`` + ``earned_time`` only, never the tutor's venv-only dependencies
(``tutor/__init__.py`` is empty). Install: see ``DOCS-evening-gate.md``.
"""

from __future__ import annotations

import argparse
import logging
import sys
from typing import TYPE_CHECKING, Any, Final

import earned_time
import gatelock
from gatelock.morning_session import MORNING_SESSION_FILE, morning_skip
from gatelock.night_lockdown import NIGHT_LOCKDOWN_STAMP, evening_lockdown_today

from tutor import gate_lock
from tutor.gate_state import local_today, read_progress
from tutor.ledger_io import Paths, default_paths

if TYPE_CHECKING:
    from collections.abc import Callable
    from datetime import date

EXIT_NO_X: Final = 3
EXIT_USAGE: Final = 2
X_WAIT_SECONDS: Final = 10.0
end_evening_code: Final = gate_lock.end_evening_code
_logger: Final = logging.getLogger(__name__)


def run_evening(
    paths: Paths,
    *,
    production: bool,
    today: date | None = None,
    wait_x: Callable[..., bool] = gatelock.wait_for_x_server,
    lock_factory: Callable[..., Any] | None = None,
) -> int:
    """Decide, wait for X (bounded), lock until paid or ended; the exit code."""
    day = today or local_today()
    progress = read_progress(paths, day)
    if progress is not None and progress.paid:
        _logger.info("tutor quota paid today (%d min); no window", progress.minutes)
        return 0
    if not wait_x(timeout_s=X_WAIT_SECONDS):
        _logger.error("no X server within %.0f s; no window", X_WAIT_SECONDS)
        return EXIT_NO_X
    factory = lock_factory or gate_lock.EveningLock
    lock = factory(
        paths,
        progress,
        today=(lambda: today) if today else local_today,
        production=production,
    )
    lock.run()
    return int(lock.exit_code)


def day_hold(day: date, *, wait: bool) -> object | None:
    """Why the day gate must not lock now, or None."""
    if earned_time.TUTOR.name not in {e.name for e in earned_time.earners_for(day)}:
        return "no tutor earner today"
    skip: object | None = morning_skip(MORNING_SESSION_FILE, wait=wait)
    if skip:
        return skip
    locked_at = evening_lockdown_today(NIGHT_LOCKDOWN_STAMP)
    if locked_at is None:
        return None
    return f"night lockdown locked at {locked_at:%H:%M}"


def run_day(
    paths: Paths,
    *,
    production: bool,
    today: date | None = None,
    wait_x: Callable[..., bool] = gatelock.wait_for_x_server,
    lock_factory: Callable[..., Any] | None = None,
) -> int:
    """The day gate: nothing when held, else the evening run with ``DayLock``.

    At boot its timer fires before kuhy logs in, and the login screen refuses
    our X key. So wait for the login with no limit, and only then ask what
    holds the gate: the answer may have changed meanwhile.
    """
    wait_x(timeout_s=None)
    why = day_hold(today or local_today(), wait=production)
    if why:
        _logger.info("tutor day gate not locking: %s", why)
        return 0
    return run_evening(
        paths,
        production=production,
        today=today,
        wait_x=wait_x,
        lock_factory=lock_factory or gate_lock.DayLock,
    )


def main(argv: list[str] | None = None) -> int:
    """Parse arguments and run ``--evening`` (the chain's rung) or ``--day``."""
    parser = argparse.ArgumentParser(prog="python -m tutor.gate")
    parser.add_argument("--production", action="store_true")
    parser.add_argument("--evening", action="store_true")
    parser.add_argument("--day", action="store_true")
    args = parser.parse_args(argv)
    if args.evening == args.day:
        sys.stderr.write("usage: python -m tutor.gate [--production] --evening|--day\n")
        return EXIT_USAGE
    logging.basicConfig(level=logging.INFO, format="tutor.gate: %(message)s")
    run = run_day if args.day else run_evening
    return run(default_paths(), production=args.production)


if __name__ == "__main__":  # pragma: no cover
    sys.exit(main())
