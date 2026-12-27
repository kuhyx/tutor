# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Credited active minutes ("units") and how they reach the signed ledger.

The clock releases one unit per active minute; this module turns released
units into ledger rows and keeps the books on what was paid.

**Cadence.** One row per engine turn, carrying every minute the clock
released in that turn (the clock only accrues at events anyway), not one row
per minute: each ledger write fires screen-locker's ``earner-bonus.path``,
which rewrites the shutdown schedule. The resume top-up and the day's
back-credit write one row per contiguous span of one session the same way. A
span never crosses local midnight (the row's ``ended_at`` picks the day), so
:func:`spans` splits at it and at any gap.

**Rows.** A logged ``credit`` row (also the receipt shown on the page) has
``block`` = the session's last minute in the row, ``span`` = minutes requested,
``minutes`` = minutes the ledger finally paid (the writer trims at the daily
cap), plus the receipt fields and the session's cumulative ``checks_passed``.
It covers minutes ``(block - span, block]``. A legacy row (a 15-minute block,
no ``span``) with ``block`` = b covers ``(15 (b - 1), 15 b]`` and paid 15.
The page's "credited" figures come from these receipts (a log / UI record);
what is actually paid, and so what still needs a row, is asked of the ledger
(``credit.session_minutes``), never of the receipts.
"""

from __future__ import annotations

import logging
import threading
from typing import TYPE_CHECKING, Any, Final

from tutor import clock, credit, focus_hook, ledger_pay
from tutor.ledger_io import LedgerError, default_paths, read_key, read_rows

if TYPE_CHECKING:
    from collections.abc import Callable, Collection, Iterable

    from tutor.cards import Card
    from tutor.clock import BlockReady

LEGACY_BLOCK_MINUTES: Final = ledger_pay.LEGACY_MINUTES
# "What is paid already" and the write are one step: the engine and the phone's
# take-in may pay the same session, and overlapping rows have different ids.
_PAYING: Final = threading.RLock()
_logger = logging.getLogger(__name__)


def spans(units: Iterable[BlockReady]) -> list[list[BlockReady]]:
    """``units`` split into runs of consecutive minutes ending on one local day."""
    out: list[list[BlockReady]] = []
    for unit in units:
        same_day = (
            bool(out)
            and credit.local_day(out[-1][-1].ended_at)[0]
            == (credit.local_day(unit.ended_at)[0])
        )
        if out and same_day and out[-1][-1].block + 1 == unit.block:
            out[-1].append(unit)
        else:
            out.append([unit])
    return out


def credit_row(
    last: BlockReady, span: int, receipt: credit.CreditReceipt
) -> dict[str, Any]:
    """The receipt / ``credit`` transcript row for one ledger write."""
    return {
        "block": last.block,
        "span": span,
        "checks_passed": last.checks_passed,
        "recorded": receipt.recorded,
        "minutes": receipt.minutes,
        "minutes_today": receipt.minutes_today,
        "entry_id": receipt.entry_id,
        "error": receipt.error,
    }


def credit_units(
    units: Iterable[BlockReady],
    session_id: str,
    *,
    now: float,
    subject: str | None = None,
    taught: ledger_pay.Taught
    | Callable[[BlockReady], ledger_pay.Taught | None]
    | None = None,
) -> list[dict[str, Any]]:
    """Write one ledger row per span of ``units``; the rows to log, in order.

    Minutes the ledger already pays for this session are skipped, whatever the
    transcript's receipts say (a write whose read-back failed did land). Stops
    after a daily-cap refusal: no later minute of the day can pay either.
    A learner turn on ``subject`` that paid also counts as focus work when the
    active focus project lists it (``focus_hook``; never raises). ``taught``
    (subject and module) goes into each row only for a teaching turn (C1);
    may instead be a function of the span's last unit (review minutes: each
    ends on its own card); ``None`` leaves that row untagged.
    """
    rows: list[dict[str, Any]] = []
    beat_at: float | None = None  # when the last recorded unit was earned
    with _PAYING:
        paid = credit.session_minutes(session_id)
        for group in spans(u for u in units if u.block not in paid):
            last = group[-1]
            tag = taught(last) if callable(taught) else taught
            receipt = credit.credit_span(
                last, len(group), session_id, now=now, **(tag or {})
            )
            rows.append(credit_row(last, len(group), receipt))
            if receipt.recorded:
                beat_at = last.ended_at
            if receipt.error == credit.DAILY_CAP_ERROR:
                break
    if subject and any(r["recorded"] for r in rows):
        focus_hook.heartbeat(subject, now, clock.activity_time(now, beat_at))
    return rows


def teaching_units(
    units: Iterable[BlockReady],
    session_id: str,
    *,
    now: float,
    subject: str,
    card: Card | None,
) -> list[dict[str, Any]]:
    """:func:`credit_units` for an engine (teaching) turn on ``card`` of ``subject``.

    The rows name the subject and the card's module (its topic stem; for a
    curriculum subject the plan's module id), so a reader can tell which
    module the minutes taught (contract C1); with no card, the subject only
    (it still picks the row's kind, ``ledger_pay.kind_for``). Drill, app
    review, Anki, leftover and carry rows never come through here.
    """
    taught = (
        ledger_pay.Taught(subject=subject, module=card.topic.stem)
        if card
        else ledger_pay.Taught(subject=subject)
    )
    return credit_units(units, session_id, now=now, subject=subject, taught=taught)


def paid_minutes(receipts: Iterable[dict[str, Any]]) -> int:
    """Minutes the recorded rows of one session paid (legacy rows: 15)."""
    return sum(
        int(r["minutes"]) if "span" in r else LEGACY_BLOCK_MINUTES
        for r in receipts
        if r.get("recorded")
    )


def minutes_today(receipts: Iterable[dict[str, Any]]) -> int:
    """Today's ledger total as the newest recorded rows saw it (legacy: x15)."""
    return max(
        (
            int(r["minutes_today"])
            if "span" in r
            else int(r.get("units_today", 0)) * LEGACY_BLOCK_MINUTES
            for r in receipts
            if r.get("recorded")
        ),
        default=0,
    )


def ledger_minutes_today(
    at: float, kinds: Collection[str] = ledger_pay.BONUS_KINDS
) -> int:
    """What the ledger's verified rows of ``kinds`` pay on ``at``'s local day.

    Every source (lessons, reviews, Anki, leftover, carry); by default the
    tutor bonus's ``credit`` rows. The ledger's own word, not a receipt's: 0
    when the key or ledger is unreadable.
    """
    where = default_paths()
    key = read_key(where.key_file)
    if key is None:
        return 0
    try:
        paid = ledger_pay.paying(read_rows(where.ledger), key, kinds)
    except LedgerError as exc:
        _logger.warning("ledger unreadable, today's credit unknown: %s", exc)
        return 0
    _, lo, hi = credit.local_day(at)
    return ledger_pay.minutes_between(paid, lo, hi)
