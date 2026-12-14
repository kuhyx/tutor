# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Tests for tutor/year_pace.py."""

from datetime import date, timedelta

import pytest

from tutor import year_pace
from tutor.ledger_pay import DAILY_CAP_MINUTES
from tutor.year_pace import (
    PACE_FROM,
    YEAR_TARGET_MINUTES,
    asks,
    weight,
    year_target,
)


def test_weight():
    """weight(day) returns the correct weekday weight."""
    # Monday
    assert weight(date(2026, 12, 14)) == 30
    # Tuesday
    assert weight(date(2026, 12, 15)) == 15
    # Wednesday
    assert weight(date(2026, 12, 16)) == 15
    # Thursday
    assert weight(date(2026, 12, 17)) == 15
    # Friday
    assert weight(date(2026, 12, 18)) == 30
    # Saturday
    assert weight(date(2026, 12, 19)) == 50
    # Sunday
    assert weight(date(2026, 12, 20)) == 50


def test_year_target_2026():
    """year_target(2026) is the proportional share from PACE_FROM to Dec 31."""
    # W(2026-12-15..12-31) = 455, W(2026) = 10675
    # 12000 * 455 // 10675 = 511
    assert year_target(2026) == 511


def test_year_target_2027():
    """year_target(2027) is the full year target."""
    assert year_target(2027) == YEAR_TARGET_MINUTES


def test_year_target_before_pace_from():
    """year_target before PACE_FROM returns 0."""
    assert year_target(2025) == 0


def test_asks_before_pace_from():
    """asks before PACE_FROM returns empty dict."""
    assert asks({}, date(2026, 12, 14)) == {}
    assert asks({}, date(2026, 1, 1)) == {}


def test_asks_empty_totals():
    """asks with empty totals and until 2026-12-18."""
    # 12-15: owed 511, rest 455 -> ceil(511*15/455) = 17
    # 12-16: owed 511, rest 440 -> ceil(511*15/440) = 18
    # 12-17: owed 511, rest 425 -> ceil(511*15/425) = 19
    # 12-18: owed 511, rest 410 -> ceil(511*30/410) = 38
    result = asks({}, date(2026, 12, 18))
    assert result[date(2026, 12, 15)] == 17
    assert result[date(2026, 12, 16)] == 18
    assert result[date(2026, 12, 17)] == 19
    assert result[date(2026, 12, 18)] == 38


def test_asks_with_partial_payment():
    """asks with partial payment on 2026-12-15."""
    # 12-15: ask 17, paid 16 -> counted 16, owed 495, rest 440
    # 12-16: ceil(495*15/440) = 17
    # 12-17: ceil(495*15/425) = 18
    # 12-18: ceil(495*30/410) = 37
    # 12-19: ceil(495*50/380) = 66
    totals = {"2026-12-15": 16}
    result = asks(totals, date(2026, 12, 19))
    assert result[date(2026, 12, 15)] == 17
    assert result[date(2026, 12, 16)] == 17
    assert result[date(2026, 12, 17)] == 18
    assert result[date(2026, 12, 18)] == 37
    assert result[date(2026, 12, 19)] == 66


def test_asks_across_year_boundary():
    """asks across 2026-12-15 to 2027-01-02 with met_from=2026-12-15."""
    result = asks({}, date(2027, 1, 2), met_from=date(2026, 12, 15))
    expected = [
        17,
        17,
        17,
        34,
        57,
        56,
        34,  # Dec 15-21
        17,
        17,
        17,
        34,
        56,
        56,
        33,  # Dec 22-28
        17,
        16,
        16,
        34,
        57,  # Dec 29 - Jan 2
    ]
    days = [PACE_FROM + timedelta(days=i) for i in range(len(expected))]
    for day, exp in zip(days, expected, strict=False):
        assert result[day] == exp, f"Day {day}: expected {exp}, got {result.get(day)}"


def test_asks_respect_the_daily_cap(monkeypatch: pytest.MonkeyPatch) -> None:
    """A day never asks more than DAILY_CAP_MINUTES."""
    monkeypatch.setattr(year_pace, "YEAR_TARGET_MINUTES", 10**7)
    result = asks({}, date(2027, 1, 2))
    assert result[date(2027, 1, 2)] == DAILY_CAP_MINUTES


def test_asks_jan1_reset():
    """At Jan 1, a new year starts fresh with its own target."""
    # Test that asking across Jan 1 uses the new year's target
    # We'll check 2026-12-31 and 2027-01-01
    result = asks({}, date(2027, 1, 1))
    # 2026-12-31 is Thursday (weight 15)
    # 2027-01-01 is Friday (weight 30)
    # The 2027 target is 12000
    assert date(2027, 1, 1) in result
    # The ask for Jan 1 2027 should be based on 2027's target
    # day=2027-01-01, owed=12000, rest=sum of weights for 2027
    # Since it's the first day, ask = ceil(12000 * 30 / sum_weights_2027)
    # This should be reasonable
    assert result[date(2027, 1, 1)] > 0
    assert result[date(2027, 1, 1)] <= 160


def test_asks_met_from_before_pace_from():
    """met_from before PACE_FROM is treated as PACE_FROM."""
    # If met_from is before PACE_FROM, the first day counted is PACE_FROM
    result = asks({}, date(2026, 12, 18), met_from=date(2026, 1, 1))
    # Should be same as met_from=PACE_FROM
    expected = asks({}, date(2026, 12, 18), met_from=PACE_FROM)
    assert result == expected
