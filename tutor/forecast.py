# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Own minutes the evening gate will ask on each coming day (display only).

Like book-guard's pace view: every day from today on is assumed to meet its
quota exactly, and one optional ``±N`` deviation shows what a day of more (or
fewer) minutes does to the days after it. Nothing here writes the ledger.

* **today** -- :func:`tutor.carry.met_exactly`: the quota, the carry the
  worker pays (or still will), the own minutes ``left``, and the bank
  tomorrow starts with;
* **a later day** -- the carry is ``min(bank, quota)`` and the gate asks
  ``quota - carry`` own minutes; the bank loses the carry;
* **simulation** -- ``N`` own minutes more than asked on one day bank ``N``
  (capped at ``BANK_CAP``); fewer leave the quota unmet (the gate stays
  shut that evening) and bank nothing.

The worker publishes :func:`node` in ``stats.forecast``; the app runs the same
walk (``app/lib/progress/unlock_forecast.dart``) so its simulation needs no
round trip. ``contract/forecast_vectors.json`` keeps the two equal
(``DOCS-contract-carry.md`` "Forecast").

``python -m tutor forecast [--days N] [--sim ±N[@YYYY-MM-DD]]`` prints it.
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from datetime import date, timedelta
import re
import time
from typing import Any, Final

from tutor import carry
from tutor.credit import local_day

# Two weeks: a full bank (100) at the smallest quota (15) lasts 7 days.
HORIZON: Final = 14
_SIM: Final = re.compile(r"^([+-]?\d+)(?:@(\d{4}-\d{2}-\d{2}))?$")
_WEEKDAYS: Final = ("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun")


@dataclass(frozen=True)
class Inputs:
    """What every projected day is computed from (``stats.forecast``)."""

    today: carry.Met
    quotas: tuple[int, ...]
    """Each later day's quota, tomorrow first."""
    cap: int = carry.BANK_CAP
    past: tuple[int, ...] = ()
    """The quotas of this month's days before today, the 1st first."""


@dataclass(frozen=True)
class Simulation:
    """``delta`` own minutes more (or fewer) than asked on ``day``."""

    day: date
    delta: int


@dataclass(frozen=True)
class Day:
    """One projected day."""

    day: date
    quota: int
    carry: int
    """Bank minutes the worker pays that day."""
    required: int
    """Own minutes the gate asks (today: still left)."""
    bank: int
    """The balance the next day starts with."""
    simulated: int = 0

    @property
    def unmet(self) -> bool:
        """The simulation leaves the gate shut: fewer own minutes than asked."""
        return self.required > 0 and self.simulated < 0


def month_days(today: date) -> int:
    """Days after ``today`` the stats node plans: two weeks, or to month end."""
    following = date(today.year + today.month // 12, today.month % 12 + 1, 1)
    return max(HORIZON, (following - today).days - 1)


def inputs_of(
    met: carry.Met,
    days: int = HORIZON,
    paid_rows: dict[str, tuple[float, int]] | None = None,
) -> Inputs:
    """``met``, the quotas of the next ``days`` and this month's past quotas."""
    paid = paid_rows or {}
    past = carry.quotas_between(
        paid, met.day.replace(day=1), met.day - timedelta(days=1)
    )
    return Inputs(met, carry.quotas_ahead(paid, met.day, days), carry.BANK_CAP, past)


def inputs_now(moment: float | None = None, days: int = HORIZON) -> Inputs:
    """:func:`inputs_of` from the live ledger at ``moment`` (now)."""
    now = time.time() if moment is None else moment
    today = date.fromisoformat(local_day(now)[0])
    paid = carry.paid_now()
    met = carry.met_exactly(paid, today)
    return inputs_of(met, days, paid_rows=paid)


def walk(inputs: Inputs, sim: Simulation | None = None) -> list[Day]:
    """Today, then each later day, meeting the quota exactly (but ``sim``)."""
    met = inputs.today

    def extra(day: date) -> int:
        return sim.delta if sim is not None and sim.day == day else 0

    delta = extra(met.day)
    bank = min(inputs.cap, met.bank + max(0, delta))
    out = [Day(met.day, met.quota, met.carry, met.left, bank, delta)]
    for i, quota in enumerate(inputs.quotas, start=1):
        day = met.day + timedelta(days=i)
        paid = min(bank, quota)
        delta = extra(day)
        bank = min(inputs.cap, bank - paid + max(0, delta))
        out.append(Day(day, quota, paid, quota - paid, bank, delta))
    return out


def node(inputs: Inputs) -> dict[str, Any]:
    """The ``stats.forecast`` wire form."""
    met = inputs.today
    return {
        "day": met.day.isoformat(),
        "quota": met.quota,
        "carry": met.carry,
        "left": met.left,
        "bank": met.bank,
        "cap": inputs.cap,
        "quotas": list(inputs.quotas),
        "past": list(inputs.past),
    }


def from_node(raw: dict[str, Any]) -> Inputs:
    """:func:`node` read back (the contract vectors)."""
    day = date.fromisoformat(raw["day"])
    met = carry.Met(day, raw["quota"], raw["carry"], raw["left"], raw["bank"])
    return Inputs(met, tuple(raw["quotas"]), raw["cap"], tuple(raw.get("past", ())))


def parse_simulation(text: str, today: date) -> Simulation:
    """``-20@2026-12-09`` / ``+15`` / ``5`` as a :class:`Simulation`.

    Raises:
        ValueError: Not ``±N[@YYYY-MM-DD]``, or a day before today.
    """
    match = _SIM.match(text.strip())
    if match is None:
        msg = f"expected ±N[@YYYY-MM-DD], got {text!r}"
        raise ValueError(msg)
    day = date.fromisoformat(match[2]) if match[2] else today
    if day < today:
        msg = f"a simulation starts today or later, not {day}"
        raise ValueError(msg)
    return Simulation(day, int(match[1]))


def lines(days: list[Day]) -> list[str]:
    """One line per day: quota, carry, the minutes asked, the bank after."""
    out = []
    for d in days:
        sim = f"  sim {d.simulated:+d}" if d.simulated else ""
        sim += "  unmet" if d.unmet else ""
        out.append(
            f"{d.day} {_WEEKDAYS[d.day.weekday()]}  quota {d.quota:>3}"
            f"  carry {d.carry:>3}  need {d.required:>3}  bank {d.bank:>3}{sim}",
        )
    return out


def main(argv: list[str]) -> int:
    """CLI entry: print the forecast from the live ledger."""
    parser = argparse.ArgumentParser(prog="python -m tutor forecast")
    parser.add_argument("--days", type=int, default=HORIZON, help="days after today")
    parser.add_argument("--sim", default=None, help="±N[@YYYY-MM-DD]: N minutes more")
    args = parser.parse_args(argv)
    inputs = inputs_now(days=args.days)
    try:
        sim = parse_simulation(args.sim, inputs.today.day) if args.sim else None
    except ValueError as exc:
        parser.error(str(exc))
    for line in lines(walk(inputs, sim)):
        print(line)
    return 0
