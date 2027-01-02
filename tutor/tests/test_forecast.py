# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The unlock forecast: own minutes the gate asks on each coming day.

Quotas used: Thu 2026-10-22 15, Fri 10-23 30 (CARRY_FROM), Sat 10-24 /
Sun 10-25 50, Mon 10-26 30.
"""

from __future__ import annotations

from datetime import date, timedelta
import json
from pathlib import Path
from typing import Any

import pytest

from tutor import carry, forecast
from tutor.__main__ import main as tutor_main
from tutor.curriculum.stats import stats
from tutor.tests._cur import make_ctx
from tutor.tests.test_carry import _dec, at, carry_rows, own
from tutor.year_pace import YEAR_TARGET_MINUTES

VECTORS = Path(__file__).resolve().parents[2] / "contract" / "forecast_vectors.json"


def _sim(raw: dict[str, Any] | None) -> forecast.Simulation | None:
    if raw is None:
        return None
    return forecast.Simulation(date.fromisoformat(raw["day"]), raw["delta"])


def _wire(day: forecast.Day) -> dict[str, Any]:
    return {
        "day": day.day.isoformat(),
        "quota": day.quota,
        "carry": day.carry,
        "required": day.required,
        "bank": day.bank,
        "simulated": day.simulated,
        "unmet": day.unmet,
    }


@pytest.mark.parametrize(
    "vector",
    json.loads(VECTORS.read_text(encoding="utf-8")),
    ids=lambda v: v["name"],
)
def test_contract_vectors(vector: dict[str, Any]) -> None:
    inputs = forecast.from_node(vector["forecast"])
    assert forecast.node(inputs) == vector["forecast"]
    days = forecast.walk(inputs, _sim(vector["sim"]))
    assert [_wire(d) for d in days] == vector["days"]


def test_before_the_bank_today_asks_the_rest_of_its_quota() -> None:
    own(22, 10)
    met = carry.met_now(at(22, 20))
    assert met == carry.Met(date(2026, 10, 22), 15, 0, 5, 0)


def test_unspent_carry_counts_as_paid_today() -> None:
    own(23, 70)  # quota 30: 40 banked
    expected = carry.Met(date(2026, 10, 24), 50, 40, 10, 0)
    assert carry.met_now(at(24, 9)) == expected  # the worker has not spent yet
    carry.spend(now=at(24, 9))
    assert len(carry_rows()) == 1
    assert carry.met_now(at(24, 9)) == expected


def test_own_minutes_past_the_quota_bank_for_tomorrow() -> None:
    own(23, 70)
    carry.spend(now=at(24, 9))
    own(24, 30, hour=15)  # 40 carry + 30 own on a 50 quota: 20 banked
    assert carry.met_now(at(24, 20)) == carry.Met(date(2026, 10, 24), 50, 40, 0, 20)
    days = forecast.walk(forecast.inputs_now(at(24, 20), days=2))
    assert [(d.carry, d.required, d.bank) for d in days] == [
        (40, 0, 20),
        (20, 30, 0),  # Sun 50
        (0, 30, 0),  # Mon 30
    ]


def test_stats_publish_the_forecast_inputs(tmp_path: Path) -> None:
    own(23, 70)
    ctx, fakes = make_ctx(tmp_path / "data")
    fakes.now[0] = int(at(23, 20) * 1000)
    node = stats(ctx)["forecast"]
    assert node == {
        "day": "2026-10-23",
        "quota": 30,
        "carry": 0,
        "left": 0,
        "bank": 40,
        "cap": carry.BANK_CAP,
        "quotas": [50, 50, 30, 15, 15, 15, 30, 50, 50, 30, 15, 15, 15, 30],
        # Oct 1-11 had no weekday quota yet (60); Mon 10-12 on: 30/15/50.
        "past": [60] * 11 + [30, 15, 15, 15, 30, 50, 50, 30, 15, 15, 15],
    }
    assert len(node["quotas"]) == forecast.HORIZON


def test_simulation_parses_a_signed_delta_and_an_optional_day() -> None:
    today = date(2026, 12, 7)
    assert forecast.parse_simulation(" +15 ", today) == forecast.Simulation(today, 15)
    assert forecast.parse_simulation("-20@2026-12-09", today) == forecast.Simulation(
        date(2026, 12, 9),
        -20,
    )
    with pytest.raises(ValueError, match="expected"):
        forecast.parse_simulation("lots", today)
    with pytest.raises(ValueError, match="today or later"):
        forecast.parse_simulation("5@2026-12-06", today)


def test_cli_prints_today_and_the_days_after(
    capsys: pytest.CaptureFixture[str],
) -> None:
    assert tutor_main(["forecast", "--days", "2", "--sim", "-1"]) == 0
    out = capsys.readouterr().out.splitlines()
    assert len(out) == 3
    assert "quota" in out[0]
    assert "need" in out[2]
    assert "sim -1  unmet" in out[0]


def test_cli_refuses_a_bad_simulation(capsys: pytest.CaptureFixture[str]) -> None:
    with pytest.raises(SystemExit) as exit_info:
        forecast.main(["--sim", "x"])
    assert exit_info.value.code == 2
    assert "expected" in capsys.readouterr().err


def test_cli_defaults_to_two_weeks(capsys: pytest.CaptureFixture[str]) -> None:
    assert forecast.main([]) == 0
    assert len(capsys.readouterr().out.splitlines()) == forecast.HORIZON + 1


def test_inputs_of_takes_the_year_pace_quotas() -> None:
    rows = {"s-20261214-m50": (_dec(14), 50)}
    met = carry.met_exactly(rows, date(2026, 12, 15))
    assert forecast.inputs_of(met, days=3, paid_rows=rows).quotas == (21, 21, 42)


def _days(first: date, count: int) -> list[date]:
    return [first + timedelta(days=n) for n in range(count)]


def test_early_2027_asks_more_and_april_asks_less() -> None:
    """90 minutes more a week until 31 March, then 250 h still (earned_time)."""
    plan = carry.quotas_ahead({}, date(2026, 12, 13), 383)
    asks = dict(zip(_days(date(2026, 12, 14), 383), plan, strict=True))
    week = _days(date(2027, 1, 2), 8)
    assert [asks[day] for day in week] == [71, 93, 56, 28, 28, 28, 56, 93]
    april = _days(date(2027, 4, 1), 7)
    assert sum(asks[day] for day in april) == 259  # 287 without the extra
    year = sum(ask for day, ask in asks.items() if day.year == 2027)
    assert year == YEAR_TARGET_MINUTES


def test_month_days_reach_the_month_end_or_two_weeks() -> None:
    assert forecast.month_days(date(2026, 12, 1)) == 30
    assert forecast.month_days(date(2026, 12, 14)) == 17
    assert forecast.month_days(date(2026, 12, 31)) == forecast.HORIZON
    assert forecast.month_days(date(2026, 2, 1)) == 27


def test_past_quotas_are_the_asks_the_gate_held() -> None:
    rows = {"s-20261214-m10": (_dec(14), 10)}
    # Sun 12-13 the old weekday quota, Mon 12-14 on the year pace's asks.
    assert carry.quotas_between(rows, date(2026, 12, 13), date(2026, 12, 15)) == (
        50,
        43,
        23,
    )
    assert carry.quotas_between(rows, date(2026, 12, 2), date(2026, 12, 1)) == ()
    met = carry.met_exactly(rows, date(2026, 12, 3))
    assert forecast.inputs_of(met, days=1, paid_rows=rows).past == (15, 15)


def test_an_old_node_without_past_reads_as_none() -> None:
    raw = json.loads(VECTORS.read_text(encoding="utf-8"))[1]["forecast"]
    del raw["past"]
    assert forecast.from_node(raw).past == ()
