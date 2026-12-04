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
