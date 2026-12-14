# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""tutor/year_pace.py re-exports earned_time's rule (its tests live there)."""

from __future__ import annotations

from datetime import date

import earned_time

from tutor import year_pace
from tutor.ledger_pay import DAILY_CAP_MINUTES


def test_the_rule_is_earned_times() -> None:
    assert year_pace.asks is earned_time.year_asks
    assert date(2026, 12, 14) == year_pace.PACE_FROM
    assert year_pace.YEAR_TARGET_HOURS == 250


def test_no_ask_passes_what_the_writer_records() -> None:
    """The writer's daily trim and the ask cap must agree (drift check)."""
    assert year_pace.ASK_CAP_MINUTES == DAILY_CAP_MINUTES


def test_the_first_year_asks_its_share() -> None:
    assert year_pace.year_target(2026) == 681
    assert year_pace.weight(date(2026, 12, 19)) == 50
    assert year_pace.WEIGHTS[0] == 30
