# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The signed credit writer: one HMAC-signed ledger row per span of minutes.

The learner must know *when minutes are earned* and whether they counted, so
every write is read back and verified; only a row surviving that is "recorded".

The row contract is ``earned_time`` 0.8.0's (README "tutor row contract"):
``detail.minutes`` is the positive int of active minutes the row pays (none:
a legacy 15-minute block); ``entry_id`` is ``<session>-m<n>``, ``n`` the
session's LAST credited minute in the row, so a retry rewrites the same id
and rows never overlap; ``detail.ended_at`` (when that minute ended) picks
the day, so a row never spans midnight (the caller splits). ``kind``:
``ledger_pay.kind_for`` the subject. No ``entry_id`` is written twice; the cap
sums one kind's verified minutes (legacy: 15) to :data:`DAILY_CAP_MINUTES` a day.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
import logging
import re
import time
from typing import TYPE_CHECKING, Any, Final, Unpack

import earned_time

from tutor.ledger_io import (
    LedgerError,
    Paths,
    default_paths,
    exclusive,
    read_key,
    read_rows,
    write_rows,
)
from tutor.ledger_pay import (
    DAILY_CAP_MINUTES,
    LEGACY_MINUTES,
    MINUTE_KINDS,
    Taught,
    kind_for,
    minutes_between,
    minutes_of,
    paying,
)

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.clock import BlockReady

DAILY_CAP_ERROR: Final = "daily cap"
# The daily target before earned_time's weekday quota (one unit per minute).
DAILY_TARGET_MINUTES: Final = 60
_logger = logging.getLogger(__name__)


@dataclass(frozen=True)
class CreditReceipt:
    """``recorded`` only if the re-read file holds the row verified; else ``error``.

    ``minutes``: what the row paid (0 if refused); ``minutes_today``: today's
    verified ``credit`` minutes in the ledger (capped), the tutor bonus's.
    """

    recorded: bool
    minutes: int
    minutes_today: int
    entry_id: str
    error: str | None


def local_day(ts: float) -> tuple[str, float, float]:
    """``ts``'s local date and that day's [midnight, next midnight) bounds."""
    moment = datetime.fromtimestamp(ts, tz=UTC).astimezone()
    # Each midnight gets its own offset: on a day that changes the clock,
    # that of ``ts`` is an hour off.
    start = moment.replace(hour=0, minute=0, second=0, microsecond=0, tzinfo=None)
    midnight = start.astimezone()
    following = (start + timedelta(days=1)).astimezone()
    return moment.date().isoformat(), midnight.timestamp(), following.timestamp()


def target_minutes(ts: float, *, paths: Paths | None = None) -> int:
    """Minutes the full daily reward takes on ``ts``'s local day.

    From 2026-12-14 the year pace's ask (``earned_time.tutor_quota_on``, read
    from the ledger); before it earned_time's weekday quota (15 Tue-Thu, 30
    Mon/Fri, 50 weekend from 2026-10-12); 60, one unit per minute, earlier
    or when the ledger cannot be read.
    """
    day = datetime.fromisoformat(local_day(ts)[0]).date()
    where = paths or default_paths()
    quota = earned_time.tutor_quota_on(where.ledger, where.key_file, day)
    return DAILY_TARGET_MINUTES if quota is None else quota


def entry_id_for(session_id: str, last_minute: int) -> str:
    """The deterministic id of the row whose last minute is ``last_minute``."""
    return f"{session_id}-m{int(last_minute)}"


def session_minutes(session_id: str, *, paths: Paths | None = None) -> set[int]:
    """The minutes of ``session_id`` the LEDGER's verified rows (either kind) pay.

    The only truth for "already paid" (a receipt can say "failed" for a write
    that landed). ``-m<n>`` with ``detail.minutes`` k covers ``n-k+1..n``, a
    legacy ``-b<n>`` ``15 (n-1)+1..15 n``. Unreadable key or ledger: nothing
    known paid; the write that follows reports the failure.
    """
    where = paths or default_paths()
    key = read_key(where.key_file)
    try:
        rows = read_rows(where.ledger) if key else []
    except LedgerError as exc:
        _logger.warning("ledger unreadable, no minutes known paid: %s", exc)
        return set()
    own = re.compile(rf"{re.escape(session_id)}-([bm])(\d+)", re.ASCII)
    paid: set[int] = set()
    for row in rows:
        if not (key and isinstance(row, dict) and row.get("kind") in MINUTE_KINDS):
            continue
        found = own.fullmatch(str(row.get("entry_id")))
        if found is None or not earned_time.verified(row, key):
            continue
        n = int(found[2])
        if found[1] == "b":
            paid.update(range(LEGACY_MINUTES * (n - 1) + 1, LEGACY_MINUTES * n + 1))
        else:
            paid.update(range(n - minutes_of(row) + 1, n + 1))
    return paid


def build_row(
    last: BlockReady,
    minutes: int,
    session_id: str,
    key: bytes,
    *,
    now: float,
    **taught: Unpack[Taught],
) -> dict[str, object]:
    """The signed row for ``minutes`` ending at ``last``; ``taught``: C1 keys."""
    detail: dict[str, object] = {
        "session_id": str(session_id),
        "block": int(last.block),
        "minutes": int(minutes),
        "active_seconds": float(last.active_seconds),
        "ended_at": float(last.ended_at),
        "checks_passed": int(last.checks_passed),
        "checks_total": int(last.checks_total),
    }
    detail |= {k: str(v) for k, v in taught.items()}
    row: dict[str, object] = {
        "kind": kind_for(taught.get("subject")),
        "entry_id": entry_id_for(session_id, last.block),
        "day": local_day(float(last.ended_at))[0],
        "created_at": float(now),
        "detail": detail,
    }
    row["hmac"] = str(earned_time.entry_signature(row, key))
    return row


def append_locked(
    row: dict[str, Any], ledger: Path, key: bytes
) -> tuple[str | None, int]:
    """Dedupe, cap and append ``row`` (caller holds the lock).

    Returns the refusal, if any, and the minutes the row ended up paying.
    """
    rows = read_rows(ledger)
    detail = row["detail"]  # a dict, built by build_row
    same_id = [
        r for r in rows if isinstance(r, dict) and r.get("entry_id") == row["entry_id"]
    ]
    if same_id:  # idempotent only for a genuine row of the same day
        if any(
            earned_time.verified(r, key) and r.get("day") == row["day"] for r in same_id
        ):
            return None, 0
        return "entry_id already present (unverified or another day)", 0
    _, lo, hi = local_day(float(detail["ended_at"]))
    room = DAILY_CAP_MINUTES - minutes_between(paying(rows, key, {row["kind"]}), lo, hi)
    if room <= 0:
        return DAILY_CAP_ERROR, 0
    if detail["minutes"] > room:  # trim to the remainder; the id is unchanged
        detail["minutes"] = room
        unsigned = {k: v for k, v in row.items() if k != "hmac"}
        row["hmac"] = str(earned_time.entry_signature(unsigned, key))
    write_rows(ledger, [*rows, row])
    return None, int(detail["minutes"])


def _refused(entry_id: str, error: str) -> CreditReceipt:
    """A receipt for a credit that could not even be attempted."""
    return CreditReceipt(
        recorded=False, minutes=0, minutes_today=0, entry_id=entry_id, error=error
    )


def _read_back(
    stored: list[object],
    key: bytes,
    entry_id: str,
    outcome: tuple[str | None, int],
    moment: float,
) -> CreditReceipt:
    """The re-read ledger's receipt for ``append_locked``'s (refusal, paid)."""
    refusal, paid = outcome
    paid_rows = paying(stored, key, MINUTE_KINDS)
    if refusal is None and entry_id not in paid_rows:
        refusal = "row not found verified on read-back"
    if refusal is None and not paid:  # an identical row was already there
        paid = paid_rows[entry_id][1]
    _, lo, hi = local_day(moment)
    today = minutes_between(paying(stored, key), lo, hi)  # the tutor bonus's
    return CreditReceipt(refusal is None, paid, today, entry_id, refusal)


def credit_span(
    last: BlockReady,
    minutes: int,
    session_id: str,
    *,
    paths: Paths | None = None,
    now: float | None = None,
    **taught: Unpack[Taught],
) -> CreditReceipt:
    """Append the row for ``minutes`` ending at ``last``, read back, say if it counts.

    Raises:
        ValueError: ``session_id`` is empty, or ``minutes`` / ``last.block`` is
            not positive, or ``minutes`` exceeds ``last.block``.
    """
    if not session_id or minutes < 1 or not minutes <= last.block:
        msg = (
            f"bad credit request: session {session_id!r}, {minutes} min to {last.block}"
        )
        raise ValueError(msg)
    where = paths or default_paths()
    now = time.time() if now is None else now
    entry_id = entry_id_for(session_id, last.block)
    key = read_key(where.key_file)
    if key is None:
        return _refused(entry_id, f"signing key unreadable: {where.key_file}")
    row = build_row(last, minutes, session_id, key, now=now, **taught)
    try:
        with exclusive(where.lock):
            outcome = append_locked(row, where.ledger, key)
            stored = read_rows(where.ledger)
    except (LedgerError, OSError) as exc:
        _logger.warning("credit %s not recorded: %s", entry_id, exc)
        return _refused(entry_id, str(exc))
    return _read_back(stored, key, entry_id, outcome, now)
