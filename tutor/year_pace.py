# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The yearly pace: N minutes a year, like book-guard's yearly pages.

From ``PACE_FROM`` on, the daily quota is the year pace's ask. Before it, the
quota is the earned_time weekday quota (15 Tue-Thu, 30 Mon/Fri, 50 Sat/Sun).

The target is 200 h a year (12,000 minutes, about 33 minutes a day). 5000 h
would be 13.7 h every day, more than a full-time job (about 1,800 h a year).
Today's weekday quotas add up to about 178 h a year, so 200 h is a modest
raise. ``YEAR_TARGET_HOURS`` is the one constant to change.
"""

from __future__ import annotations

from datetime import date, timedelta
from typing import TYPE_CHECKING, Final

from tutor.ledger_pay import DAILY_CAP_MINUTES

if TYPE_CHECKING:
    from collections.abc import Mapping

PACE_FROM: Final = date(2026, 12, 15)  # first day the year pace sets the quota
YEAR_TARGET_HOURS: Final = 200
YEAR_TARGET_MINUTES: Final = YEAR_TARGET_HOURS * 60  # 12_000
WEIGHTS: Final = (30, 15, 15, 15, 30, 50, 50)  # by date.weekday(), Mon..Sun


def weight(day: date) -> int:
    """Weight for a day (Mon=0..Sun=6)."""
    return WEIGHTS[day.weekday()]


def year_target(year: int) -> int:
    """The minutes ``year`` asks: the full target, but only the share of its days
    from ``PACE_FROM`` on in that first year, and 0 before it.
    """
    if year < PACE_FROM.year:
        return 0
    if year > PACE_FROM.year:
        return YEAR_TARGET_MINUTES

    # year == PACE_FROM.year: proportional share
    w_total = 0
    d = date(year, 1, 1)
    end = date(year, 12, 31)
    while d <= end:
        w_total += weight(d)
        d += timedelta(days=1)

    w_from = 0
    d = PACE_FROM
    while d <= end:
        w_from += weight(d)
        d += timedelta(days=1)

    return YEAR_TARGET_MINUTES * w_from // w_total


def asks(
    totals: Mapping[str, int],
    until: date,
    *,
    met_from: date | None = None,
) -> dict[date, int]:
    """Each day's ask from ``PACE_FROM`` through ``until`` (by date).

    ``totals`` maps an ISO day to the verified minutes it paid. A day counts at
    most its ask; what it leaves unfilled is spread over the rest of the year
    at the next dawn. From ``met_from`` on every day is assumed to meet its ask.
    """
    out: dict[date, int] = {}
    if until < PACE_FROM:
        return out

    day = PACE_FROM
    owed = 0
    rest = 0

    while day <= until:
        # At PACE_FROM and every Jan 1: reset owed and rest for the new year
        if day == PACE_FROM or (day.month == 1 and day.day == 1):
            owed = year_target(day.year)
            rest = 0
            d = day
            end = date(day.year, 12, 31)
            while d <= end:
                rest += weight(d)
                d += timedelta(days=1)

        w = weight(day)
        # integer ceil: -(-a // b)  (rest is never 0 here; current day's weight is in it)
        ask = -(-owed * w // rest)
        ask = min(DAILY_CAP_MINUTES, max(0, ask))
        out[day] = ask

        day_iso = day.isoformat()
        paid_today = totals.get(day_iso, 0)
        if met_from is not None and day >= met_from:
            counted = ask
        else:
            counted = min(paid_today, ask)

        owed -= counted
        rest -= w
        day += timedelta(days=1)

    return out
