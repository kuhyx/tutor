# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""scripts/e2e_stale_gate.py: F35's one due card holds S, and its rewrite still does."""

from __future__ import annotations

import importlib
import json
import sys
from typing import TYPE_CHECKING, Any

import pytest

from tutor.curriculum import retained
from tutor.curriculum.context import Context
from tutor.tests._cur import T0, D, card, make_ctx, module, subject, taught
from tutor.tests._fallback_support import MIN, NOW, SCRIPTS, car, sandbox

if TYPE_CHECKING:
    from pathlib import Path


@pytest.fixture
def stale(monkeypatch: pytest.MonkeyPatch) -> Any:
    """``e2e_stale_gate``, imported as `up` runs it."""
    monkeypatch.syspath_prepend(str(SCRIPTS))
    for name in ("e2e_seed", "e2e_stale_gate"):
        monkeypatch.delitem(sys.modules, name, raising=False)
    return importlib.import_module("e2e_stale_gate")


@pytest.fixture
def data(tmp_path: Path) -> Path:
    """A sandbox data dir whose worker is ``dev-pc``."""
    return sandbox(tmp_path)


def held(data: Path) -> tuple[str, ...]:
    """What holds car's next card now."""
    ctx = Context(data, device="t")
    return retained.hold(ctx, ctx.fold(), NOW, "car").cards


def test_one_card_of_another_subject_is_the_only_due_one(
    stale: Any, data: Path
) -> None:
    ctx = car(data, a1=T0, a2=T0)
    found = {"y1": card("y", 1), "y2": card("y", 2)}
    subject(ctx, "yak", modules=[module("y", status="ready")], found=found)
    taught(ctx, "yak", "y1", T0 + MIN, 8)
    assert set(held(data)) == {"car/a1", "car/a2", "yak/y1", "zed/z1"}
    got = stale.seed(data, "car", NOW)
    assert held(data) == (f"{got['subject']}/{got['card']}",)
    assert json.loads((data.parent / "f35_seed.json").read_text()) == got


def test_with_nothing_due_an_old_again_makes_one(stale: Any, data: Path) -> None:
    ctx = car(data, a1=T0)
    rev = ctx.subjects.cards("zed")["z1"].rev
    good = {"dev": "d1", "span": (T0 + MIN, T0 + 2 * MIN), "rev": rev}
    ctx.log.append([stale.review_event(("zed", "z1"), 4, **good)])
    ctx.log.append([stale.review_event(("car", "a1"), 4, **good)])
    now = T0 + 3 * D  # both are due later than this
    assert not retained.hold(ctx, ctx.fold(), now, "car").held
    got = stale.seed(data, "car", now)
    assert (got["subject"], got["card"]) == ("zed", "z1")
    assert retained.hold(ctx, ctx.fold(), now, "car").cards == ("zed/z1",)


def test_a_rewrite_outlives_the_old_wordings_flag(stale: Any, data: Path) -> None:
    car(data, a1=T0)
    got = stale.seed(data, "car", NOW)
    assert stale.rewrite(data, got) == got["rev"] + 1
    ctx = Context(data, device="phone")
    front = ctx.subjects.cards(got["subject"])[got["card"]].front
    assert front == stale.REWRITTEN + got["front"]
    flag = {"dev": "phone", "eid": stale.ulid(NOW), "k": "flag", "at": NOW}
    ref = {"s": got["subject"], "c": got["card"], "rev": got["rev"], "reason": ""}
    ctx.log.append([{**flag, **ref}])
    assert held(data) == (f"{got['subject']}/{got['card']}",)


def test_refuses_a_subject_nothing_can_hold(stale: Any, data: Path) -> None:
    ctx, _ = make_ctx(data)
    subject(ctx, modules=[module("a", status="ready")], found={"a1": card("a", 1)})
    with pytest.raises(stale.SeedError, match="no taught card outside car"):
        stale.seed(data, "car", NOW)
    taught(ctx, "car", "a1", T0)
    with pytest.raises(stale.SeedError, match="no untaught card"):
        stale.seed(data, "car", NOW)
    with pytest.raises(stale.SeedError, match="LeetCode"):
        stale.seed(data, min(stale.GATED), NOW)
