# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Flagged cards are reworked on their own (``redraft.auto``)."""

from __future__ import annotations

import json
from typing import TYPE_CHECKING, Any

from tutor.curriculum.ids import ulid
from tutor.curriculum.redraft import auto, run
from tutor.tests._cur import T0, card, module, subject
from tutor.tests._redraft import car

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.curriculum.context import Context
    from tutor.tests._cur import Fakes


def _flag(ctx: Context, n: int, cid: str, rev: int = 1, subj: str = "car") -> str:
    at = T0 + n * 1000
    eid = ulid(at, bytes([n % 256] * 10))
    event: dict[str, Any] = {"dev": "d1", "eid": eid, "k": "flag", "at": at}
    ctx.log.append([{**event, "s": subj, "c": cid, "rev": rev, "reason": "unclear"}])
    return eid


def _at(fakes: Fakes, n: int, quiet: bool = True) -> None:
    """The clock ``QUIET_MS`` (or one second less) after flag ``n``."""
    fakes.now[0] = T0 + n * 1000 + auto.QUIET_MS - (0 if quiet else 1000)


def _finish(ctx: Context) -> None:
    """Mark every queued unit done, as the drain would."""
    for unit in run.units(ctx):
        unit.state = run.DONE
        run.update(ctx, unit)


def test_a_burst_of_flags_waits_until_quiet_then_queues_its_modules(
    tmp_path: Path,
) -> None:
    ctx, fakes = car(tmp_path)
    first, second = _flag(ctx, 5, "old-1"), _flag(ctx, 9, "old-2")
    _at(fakes, 9, quiet=False)
    assert auto.start(ctx) == []
    assert not run.exists(ctx)
    _at(fakes, 9)
    assert auto.start(ctx) == ["car/a"]
    assert [u.name for u in run.pending(ctx)] == ["car/a"]
    tried = json.loads((run.root(ctx) / "auto.json").read_text())["tried"]
    assert tried == sorted([first, second])
    assert run.before(ctx, "car").flags == {"old-1": ["unclear"], "old-2": ["unclear"]}


def test_a_flag_is_tried_once_and_a_new_flag_is_tried_again(tmp_path: Path) -> None:
    ctx, fakes = car(tmp_path)
    _flag(ctx, 5, "old-1")
    _at(fakes, 5)
    assert auto.start(ctx) == ["car/a"]
    assert auto.start(ctx) == []  # the run is pending
    _finish(ctx)
    assert auto.start(ctx) == []  # the redraft kept old-1, still flagged: no loop
    _flag(ctx, 400, "old-1")
    _at(fakes, 400)
    assert auto.start(ctx) == ["car/a"]


def test_a_manual_run_of_the_module_counts_as_trying_older_flags(
    tmp_path: Path,
) -> None:
    ctx, fakes = car(tmp_path)
    _flag(ctx, 5, "old-1")
    _at(fakes, 5)
    run.start(ctx, only=frozenset({"car/a"}))
    _finish(ctx)
    assert auto.open_flags(ctx) == {}
    _flag(ctx, 900, "old-2")
    assert list(auto.open_flags(ctx)) == ["car/a"]


def test_stale_suspended_archived_and_unknown_flags_are_not_open(
    tmp_path: Path,
) -> None:
    ctx, fakes = car(tmp_path)
    cards = ctx.subjects.cards("car")
    _flag(ctx, 1, "old-1", rev=2)  # another rev than the card's: not on this text
    _flag(ctx, 2, "gone")  # no such card
    _flag(ctx, 3, "old-2", subj="bus")  # no such subject
    subject(
        ctx,
        "van",
        modules=[module("a", status="ready")],
        found={"v": card("a", 1, suspended=True), "w": card("a", 2)},
    )
    _flag(ctx, 4, "v", subj="van")
    subject(
        ctx, "old", modules=[module("a", status="ready")], found={"o": card("a", 1)}
    )
    archive = {"dev": "dev-pc", "eid": ulid(T0, bytes([99] * 10)), "at": T0}
    ctx.log.append([{**archive, "k": "subject_archive", "s": "old"}])
    _flag(ctx, 6, "o", subj="old")
    _at(fakes, 6)
    assert cards["old-1"].rev == 1
    assert auto.open_flags(ctx) == {}
    assert auto.start(ctx) == []
