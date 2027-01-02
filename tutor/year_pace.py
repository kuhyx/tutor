# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The yearly pace: N minutes a year, like book-guard's yearly pages.

The rule lives in ``earned_time`` (``earned_time._year_pace``), so the
evening gate, the reward and this repo's carry bank and forecast all read one
copy: 250 h a year from ``PACE_FROM`` (2026-12-14), each dawn's ask
``ceil(owed * weight / rest)`` by the old weekday weights (15 Tue-Thu, 30
Mon/Fri, 50 Sat/Sun), a short day's gap spread over the rest of the year, a
year's shortfall moved to the next, no ask above 160.
From 2027-01-03 to 2027-03-31 a week asks 90 minutes more (kuhy, 2027-01-02);
the year stays at 250 h, so the days from 1 April on ask less. 250 h was kuhy's pick
(2026-12-14) against his ~144 h a year pace then; 5000 h is 13.7 h a day.
"""

from __future__ import annotations

from earned_time import PACE_FROM, YEAR_TARGET_HOURS, YEAR_TARGET_MINUTES
from earned_time import year_asks as asks
from earned_time._year_pace import ASK_CAP_MINUTES, WEIGHTS, weight, year_target

__all__ = [
    "ASK_CAP_MINUTES",
    "PACE_FROM",
    "WEIGHTS",
    "YEAR_TARGET_HOURS",
    "YEAR_TARGET_MINUTES",
    "asks",
    "weight",
    "year_target",
]
