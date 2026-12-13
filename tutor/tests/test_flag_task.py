# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The server's flag fixer: one worker per module, its cards one at a time."""

from __future__ import annotations

import asyncio
import time
from typing import TYPE_CHECKING, Any

from tutor.curriculum import flag_fix, flag_scan
from tutor.curriculum.redraft import run
from tutor.relay import flag_task
from tutor.relay.curriculum_sync import CurriculumSync
from tutor.relay.flag_task import FlagWork
from tutor.relay.redraft_task import SWITCH_ENV
from tutor.tests._cur import card, module, subject
from tutor.tests._fake_rtdb import FakeRtdb
from tutor.tests._relay_support import engine, wiring
from tutor.tests.test_flag_scan import flag

if TYPE_CHECKING:
    from pathlib import Path

    import pytest

    from tutor.curriculum.context import Context


class _Sync(CurriculumSync):
    """Counts syncs instead of publishing."""

    def __init__(self, w: Any) -> None:
        super().__init__(w)
        self.synced: list[str] = []

    async def sync(self) -> None:
        self.synced.append("sync")


def _work(tmp_path: Path) -> tuple[FlagWork, Context, list[str]]:
    """Cards ``x``, ``y`` (module a) and ``z`` (module b); ``synced`` per sync."""
    eng, _ = engine(tmp_path)
    w = wiring(FakeRtdb(), eng)
    mods = [module("a", status="ready"), module("b", "a", status="ready")]
    found = {"x": card("a", 1), "y": card("a", 2), "z": card("b", 3)}
    subject(eng.ctx, modules=mods, found=found)
    sync = _Sync(w)
    return FlagWork(w, sync, lambda: False), eng.ctx, sync.synced


async def _drain(work: FlagWork) -> list[str]:
    started = await work.once()
    await asyncio.gather(*work.workers.values())
    return started


def test_one_worker_per_module_fixes_its_cards_in_turn(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    work, ctx, synced = _work(tmp_path)
    flag(ctx, 1, "x")
    flag(ctx, 2, "z")
    flag(ctx, 3, "y")
    order: list[str] = []
    running: dict[str, int] = {}

    def fix(c: Context, found: flag_scan.Flagged, wait: Any) -> flag_fix.Outcome:
        wait()
        running[found.module] = running.get(found.module, 0) + 1
        assert running[found.module] == 1  # one fix at a time per module
        order.append(found.card)
        time.sleep(0.01)
        running[found.module] -= 1
        flag_scan.mark(c, found.eids)
        return flag_fix.Outcome(found.subject, found.card, found.eids, ok=True)

    monkeypatch.setattr(flag_fix, "fix", fix)
    assert asyncio.run(_drain(work)) == ["car/a", "car/b"]
    assert [c for c in order if c != "z"] == ["x", "y"]
    assert sorted(order) == ["x", "y", "z"]
    assert synced == ["sync"] * 3
    assert work.workers == {}
    assert asyncio.run(work.once()) == []


def test_a_failed_fix_rests_its_card_and_a_held_module_waits(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    work, ctx, synced = _work(tmp_path)
    flag(ctx, 1, "x")
    calls: list[str] = []

    def fix(_c: Context, found: flag_scan.Flagged, _wait: Any) -> flag_fix.Outcome:
        calls.append(found.card)
        msg = "model down"
        raise RuntimeError(msg)

    monkeypatch.setattr(flag_fix, "fix", fix)
    assert asyncio.run(_drain(work)) == ["car/a"]
    assert (calls, synced) == (["x"], [])
    assert asyncio.run(work.once()) == []  # x rests for RETRY_S
    now = time.monotonic()
    monkeypatch.setattr(time, "monotonic", lambda: now + flag_task.RETRY_S)
    held = [type("Unit", (), {"name": "car/a"})()]
    monkeypatch.setattr(run, "pending", lambda _c: held)
    assert asyncio.run(work.once()) == []  # a redraft run holds module a
    monkeypatch.setattr(run, "pending", lambda _c: [])
    assert asyncio.run(_drain(work)) == ["car/a"]
    assert calls == ["x", "x"]


def test_wait_blocks_while_busy_and_the_switch_turns_it_off(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    work, _, _ = _work(tmp_path)
    busy = [True, True, False]
    work.busy = lambda: busy.pop(0)
    naps: list[float] = []
    monkeypatch.setattr(time, "sleep", naps.append)
    work.wait()
    assert naps == [1.0, 1.0]
    monkeypatch.setenv(SWITCH_ENV, "off")
    asyncio.run(work.run())  # returns at once
