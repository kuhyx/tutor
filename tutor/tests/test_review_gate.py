# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Post-mortem prefix-sums, module planning: the review gate of ``module_state``.

A module flips to done only when every live card is taught and every taught
card has a review; a module already signed done is never flipped back by it.
"""

from __future__ import annotations

import json
from typing import TYPE_CHECKING, Any

import pytest

from tutor.curriculum import module_state, module_state_cli
from tutor.curriculum.eventlog import worker_event
from tutor.tests._cur import T0, card, make_ctx, module, review, subject
from tutor.tests._phase import grant

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.curriculum.context import Context

LC = "leetcode-easy-algorithms-in-typescript"


@pytest.fixture(autouse=True)
def _gate(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(module_state, "REVIEW_GATE", True)
    grant((LC, "a"), (LC, "b"))


def _flips(root: Path) -> list[tuple[str, bool]]:
    path = root / "module_state.json"
    rows: list[dict[str, Any]] = (
        json.loads(path.read_text())["entries"] if path.exists() else []
    )
    return [(r["detail"]["module"], r["detail"]["done"]) for r in rows]


def _ctx(tmp_path: Path, **found: Any) -> Context:
    ctx, _ = make_ctx(tmp_path)
    mods = [module("a", status="ready"), module("b", status="ready")]
    subject(ctx, LC, modules=mods, found=found)
    return ctx


def _teach(ctx: Context, cid: str, at: int = T0) -> None:
    ctx.log.append([worker_event("taught", (LC, cid), dev=ctx.device, at=at)])


def test_taught_without_a_review_holds_the_module_until_reviewed(
    tmp_path: Path,
) -> None:
    ctx = _ctx(tmp_path, a0=card("a", 0), a1=card("a", 1))
    _teach(ctx, "a0")
    _teach(ctx, "a1")
    assert _flips(tmp_path) == []  # all taught, none reviewed: held
    (why,) = [
        s.why() for m, s in module_state.statuses(tmp_path, LC).items() if m == "a"
    ]
    assert why == "taught with 0 reviews: a0, a1"
    review(ctx, LC, "a0", T0 + 1_000, 3)
    assert _flips(tmp_path) == []  # a1 still has 0 reviews
    review(ctx, LC, "a1", T0 + 2_000, 1)  # even an Again is a review
    assert _flips(tmp_path) == [("a", True)]


def test_a_module_signed_done_is_not_reopened_by_the_gate(tmp_path: Path) -> None:
    ctx = _ctx(tmp_path, a0=card("a", 0))
    _teach(ctx, "a0")
    review(ctx, LC, "a0", T0 + 1_000, 3)
    assert _flips(tmp_path) == [("a", True)]
    _teach(ctx, "a0", at=T0 + 5_000)  # re-taught: its reviews start over
    module_state.reconcile(tmp_path, LC, T0 / 1000 + 6)
    assert _flips(tmp_path) == [("a", True)]  # still done, no new row


def test_module_state_cli_names_why_a_module_is_held(tmp_path: Path) -> None:
    ctx = _ctx(tmp_path, a0=card("a", 0), a1=card("a", 1), b0=card("b", 0))
    _teach(ctx, "a0")
    _teach(ctx, "b0")
    review(ctx, LC, "b0", T0 + 1_000, 3)
    assert module_state_cli.lines(tmp_path, LC) == [
        "a: no row (held: 1 untaught; taught with 0 reviews: a0)  [2 live]",
        "b: done  [1 live]",
    ]


def _flag(ctx: Context, cid: str, at: int, rev: int = 0) -> None:
    from tutor.curriculum.ids import ulid

    event = {"dev": "d1", "eid": ulid(at, bytes([7] * 10)), "k": "flag"}
    ctx.log.append([{**event, "s": LC, "c": cid, "at": at, "rev": rev}])


def _held(root: Path) -> dict[str, Any]:
    return json.loads((root / module_state.HELD_FILE).read_text())


def test_a_flagged_unreviewed_card_is_listed_apart(tmp_path: Path) -> None:
    ctx = _ctx(tmp_path, a0=card("a", 0), a1=card("a", 1), b0=card("b", 0))
    _teach(ctx, "a0")
    _teach(ctx, "a1")
    _flag(ctx, "a1", T0 + 500)
    (status,) = [s for m, s in module_state.statuses(tmp_path, LC).items() if m == "a"]
    assert status.why() == "taught with 0 reviews: a0; flagged with 0 reviews: a1"
    assert _held(tmp_path) == {
        "version": 1,
        "subjects": {
            LC: {
                "a": {
                    "untaught": [],
                    "unreviewed": ["a0"],
                    "flagged": ["a1"],
                    "help": [],
                },
                "b": {"untaught": ["b0"], "unreviewed": [], "flagged": [], "help": []},
            }
        },
    }


def test_the_held_file_drops_a_done_module_and_keeps_other_subjects(
    tmp_path: Path,
) -> None:
    (tmp_path / module_state.HELD_FILE).write_text(
        '{"version": 1, "subjects": {"x": {}}}'
    )
    ctx = _ctx(tmp_path, a0=card("a", 0))
    _teach(ctx, "a0")
    review(ctx, LC, "a0", T0 + 1_000, 3)
    assert _held(tmp_path)["subjects"] == {"x": {}, LC: {}}


def test_a_bad_held_file_is_rewritten(tmp_path: Path) -> None:
    (tmp_path / module_state.HELD_FILE).write_text("[1]")
    ctx = _ctx(tmp_path, a0=card("a", 0))
    _teach(ctx, "a0")
    assert _held(tmp_path)["subjects"] == {
        LC: {"a": {"untaught": [], "unreviewed": ["a0"], "flagged": [], "help": []}}
    }


def test_a_flagged_card_alone_does_not_hold_the_module(tmp_path: Path) -> None:
    ctx = _ctx(tmp_path, a0=card("a", 0), a1=card("a", 1))
    _teach(ctx, "a0")
    _teach(ctx, "a1")
    review(ctx, LC, "a0", T0 + 1_000, 3)
    assert _flips(tmp_path) == []  # a1: taught, 0 reviews
    _flag(ctx, "a1", T0 + 2_000)
    assert _flips(tmp_path) == [("a", True)]  # the flag lets it through
    assert _held(tmp_path)["subjects"] == {LC: {}}


def test_an_edited_flagged_card_holds_again_until_reviewed(tmp_path: Path) -> None:
    ctx = _ctx(tmp_path, a0=card("a", 0), a1=card("a", 1), b0=card("b", 0))
    _teach(ctx, "a0")
    _teach(ctx, "a1")
    _flag(ctx, "a1", T0 + 500, rev=5)  # a flag on another wording: not this one
    (status,) = [s for m, s in module_state.statuses(tmp_path, LC).items() if m == "a"]
    assert (status.unreviewed, status.flagged) == (["a0", "a1"], [])
    assert not status.ready


def _start(root: Path, sid: str, cid: str, at: int, *, struggle: bool = True) -> None:
    from datetime import UTC, datetime

    when = datetime.fromtimestamp(at / 1000, tz=UTC).isoformat()
    start = {"logged_at": when, "type": "start", "card": cid, "subject": LC}
    (root / "sessions").mkdir(exist_ok=True)
    body = {**start, "struggle": True} if struggle else start
    (root / "sessions" / f"{sid}.jsonl").write_text(json.dumps(body) + "\n")


def _teach_in(ctx: Context, cid: str, at: int, sid: str) -> None:
    event = worker_event("taught", (LC, cid), dev=ctx.device, at=at)
    ctx.log.append([{**event, "session": sid}])


def test_a_card_retaught_in_struggle_help_does_not_hold_the_module(
    tmp_path: Path,
) -> None:
    ctx = _ctx(tmp_path, a0=card("a", 0), a1=card("a", 1))
    _start(tmp_path, "s-help", "a1", T0 + 1_000)
    _start(tmp_path, "s-plain", "a0", T0, struggle=False)
    _teach_in(ctx, "a0", T0, "s-plain")
    assert _flips(tmp_path) == []  # a1 untaught
    _teach_in(ctx, "a1", T0 + 2_000, "s-help")
    review(ctx, LC, "a0", T0 + 3_000, 3)
    assert _flips(tmp_path) == [("a", True)]  # a1: 0 reviews, but help
    (status,) = [s for m, s in module_state.statuses(tmp_path, LC).items() if m == "a"]
    assert (status.unreviewed, status.help) == ([], ["a1"])


def test_help_asked_after_teaching_lists_the_card_as_help(tmp_path: Path) -> None:
    ctx = _ctx(tmp_path, a0=card("a", 0), a1=card("a", 1))
    _teach(ctx, "a0")
    _teach(ctx, "a1")
    _start(tmp_path, "s-old", "a0", T0 - 5_000)  # before its teaching: void
    _start(tmp_path, "s-new", "a1", T0 + 1_000)
    (status,) = [s for m, s in module_state.statuses(tmp_path, LC).items() if m == "a"]
    assert (status.unreviewed, status.help) == (["a0"], ["a1"])
    assert status.why() == "taught with 0 reviews: a0; help asked, 0 reviews: a1"
