# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``python -m tutor.gate --production --evening``: decide, wait, lock, exit code."""

from __future__ import annotations

from datetime import UTC, datetime
from types import SimpleNamespace
from typing import TYPE_CHECKING, Any, ClassVar

import earned_time
import gatelock
import pytest

from tutor import gate, gate_lock, gate_state
from tutor.tests import _gate_support as sup

if TYPE_CHECKING:
    from collections.abc import Callable


class _Lock:
    """Stands in for ``EveningLock``: records its arguments, 'runs' to a code."""

    built: ClassVar[list[_Lock]] = []
    code = 0

    def __init__(
        self,
        paths: Any,
        progress: Any,
        *,
        today: Any,
        production: bool,
    ) -> None:
        self.progress = progress
        self.production = production
        self.today = today
        self.exit_code = type(self).code
        self.ran = False
        type(self).built.append(self)

    def run(self) -> None:
        self.ran = True


@pytest.fixture(autouse=True)
def _fresh_lock() -> None:
    _Lock.built = []
    _Lock.code = 0


def _run(
    *,
    wait_x: Callable[..., bool] = lambda **_: True,
    production: bool = True,
) -> int:
    return gate.run_evening(
        sup.paths(),
        production=production,
        today=sup.TUESDAY,
        wait_x=wait_x,
        lock_factory=_Lock,
    )


def _no_x_wait(**_: Any) -> bool:
    msg = "a paid day must not wait for X"
    raise AssertionError(msg)


def test_paid_exits_zero_with_no_window_and_no_x_wait() -> None:
    sup.put(sup.paths().ledger, [sup.row(sup.TUESDAY, 15, 15)])
    assert _run(wait_x=_no_x_wait) == 0
    assert not _Lock.built


def test_no_x_within_the_bound_exits_three_without_a_window() -> None:
    seen: dict[str, Any] = {}

    def wait(**kwargs: Any) -> bool:
        seen.update(kwargs)
        return False

    assert _run(wait_x=wait) == 3
    assert seen["timeout_s"] == 10.0
    assert not _Lock.built


def test_unpaid_locks_with_todays_progress_and_returns_its_exit_code() -> None:
    sup.put(sup.paths().ledger, [sup.row(sup.TUESDAY, 7, 7)])
    _Lock.code = 10
    assert _run() == 10
    (lock,) = _Lock.built
    assert lock.ran
    assert lock.production is True
    assert lock.progress == gate_state.Progress(minutes=7, quota=15, paid=False)


def test_a_credit_that_closes_the_window_exits_zero() -> None:
    assert _run() == 0
    assert _Lock.built[0].ran


def test_could_not_check_still_locks() -> None:
    sup.paths().key_file.unlink()
    assert _run() == 0
    (lock,) = _Lock.built
    assert lock.progress is None


def test_without_evening_it_prints_usage_and_exits_two(
    capsys: pytest.CaptureFixture[str],
) -> None:
    assert gate.main(["--production"]) == 2
    assert "--evening" in capsys.readouterr().err


def test_main_passes_production_through(monkeypatch: pytest.MonkeyPatch) -> None:
    calls: list[dict[str, Any]] = []

    def fake(paths: Any, **kwargs: Any) -> int:
        calls.append(kwargs)
        return 0

    monkeypatch.setattr(gate, "run_evening", fake)
    assert gate.main(["--production", "--evening"]) == 0
    assert gate.main(["--evening"]) == 0
    assert [c["production"] for c in calls] == [True, False]


def test_end_evening_code_comes_from_the_chain_module(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    assert gate.end_evening_code() == 10
    chain = SimpleNamespace(EXIT_END_EVENING=42)
    monkeypatch.setitem(__import__("sys").modules, "gatelock.evening_chain", chain)
    monkeypatch.setattr(gatelock, "evening_chain", chain, raising=False)
    assert gate.end_evening_code() == 42


def _run_day(monkeypatch: pytest.MonkeyPatch, why: object | None) -> int:
    holds: list[tuple[Any, bool]] = []

    def hold(day: Any, *, wait: bool) -> object | None:
        holds.append((day, wait))
        return why

    monkeypatch.setattr(gate, "day_hold", hold)
    code = gate.run_day(
        sup.paths(),
        production=True,
        today=sup.TUESDAY,
        wait_x=lambda **_: True,
        lock_factory=_Lock,
    )
    assert holds == [(sup.TUESDAY, True)]
    return code


def test_the_day_gate_held_exits_zero_with_no_window(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    assert _run_day(monkeypatch, "no tutor earner today") == 0
    assert not _Lock.built


def test_the_day_gate_unpaid_locks_until_the_credit(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    sup.put(sup.paths().ledger, [sup.row(sup.TUESDAY, 4, 4)])
    assert _run_day(monkeypatch, None) == 0
    (lock,) = _Lock.built
    assert lock.ran
    assert lock.progress == gate_state.Progress(minutes=4, quota=15, paid=False)


def test_the_day_gate_paid_opens_nothing(monkeypatch: pytest.MonkeyPatch) -> None:
    sup.put(sup.paths().ledger, [sup.row(sup.TUESDAY, 15, 15)])
    assert _run_day(monkeypatch, None) == 0
    assert not _Lock.built


def test_the_day_gate_locks_with_day_lock(monkeypatch: pytest.MonkeyPatch) -> None:
    seen: list[Any] = []

    def run(_paths: Any, **kwargs: Any) -> int:
        seen.append(kwargs["lock_factory"])
        return 0

    monkeypatch.setattr(gate, "day_hold", lambda _d, *, wait: None)
    monkeypatch.setattr(gate, "run_evening", run)
    code = gate.run_day(
        sup.paths(), production=False, today=sup.TUESDAY, wait_x=lambda **_: True
    )
    assert code == 0
    assert seen == [gate_lock.DayLock]
    assert gate_lock.DayLock.ends_evening is False


def test_the_day_gate_waits_for_the_login_before_it_asks_what_holds_it(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    """At boot the login screen refuses X: wait with no limit, then decide."""
    steps: list[object] = []

    def wait(*, timeout_s: float | None) -> bool:
        steps.append(timeout_s)
        return True

    def hold(_day: object, *, wait: bool) -> str:
        steps.append(("hold", wait))
        return "night lockdown locked at 21:00"

    monkeypatch.setattr(gate, "day_hold", hold)
    code = gate.run_day(sup.paths(), production=True, today=sup.TUESDAY, wait_x=wait)
    assert code == 0
    assert steps == [None, ("hold", True)]


def _holds(
    monkeypatch: pytest.MonkeyPatch,
    *,
    earners: tuple[Any, ...] | None = None,
    skip: object | None = None,
    locked_at: Any = None,
) -> list[bool]:
    waits: list[bool] = []

    def morning(_path: Any, *, wait: bool) -> object | None:
        waits.append(wait)
        return skip

    if earners is not None:
        monkeypatch.setattr(earned_time, "earners_for", lambda _d: earners)
    monkeypatch.setattr(gate, "morning_skip", morning)
    monkeypatch.setattr(gate, "evening_lockdown_today", lambda _p: locked_at)
    return waits


def test_day_hold_a_day_without_the_tutor_earner(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    waits = _holds(monkeypatch, earners=(earned_time.CS2,))
    assert gate.day_hold(sup.TUESDAY, wait=True) == "no tutor earner today"
    assert waits == []


def test_day_hold_the_morning_carrot(monkeypatch: pytest.MonkeyPatch) -> None:
    waits = _holds(monkeypatch, earners=(earned_time.TUTOR,), skip="morning session")
    assert gate.day_hold(sup.TUESDAY, wait=True) == "morning session"
    assert waits == [True]


def test_day_hold_after_the_night_lockdown(monkeypatch: pytest.MonkeyPatch) -> None:
    _holds(
        monkeypatch,
        earners=(earned_time.TUTOR,),
        locked_at=datetime(2026, 11, 17, 21, 5, tzinfo=UTC),
    )
    assert gate.day_hold(sup.TUESDAY, wait=False) == "night lockdown locked at 21:05"


def test_day_hold_none_on_a_tutor_day(monkeypatch: pytest.MonkeyPatch) -> None:
    _holds(monkeypatch)
    assert gate.day_hold(sup.TUESDAY, wait=False) is None


def test_main_day_runs_the_day_gate(monkeypatch: pytest.MonkeyPatch) -> None:
    calls: list[str] = []

    def runner(name: str) -> Callable[..., int]:
        def run(_paths: Any, **_kwargs: Any) -> int:
            calls.append(name)
            return 0

        return run

    monkeypatch.setattr(gate, "run_day", runner("day"))
    monkeypatch.setattr(gate, "run_evening", runner("evening"))
    assert gate.main(["--production", "--day"]) == 0
    assert calls == ["day"]


def test_both_flags_is_usage(capsys: pytest.CaptureFixture[str]) -> None:
    assert gate.main(["--evening", "--day"]) == 2
    assert "--evening|--day" in capsys.readouterr().err
