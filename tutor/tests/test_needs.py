# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A module may wait for another subject (``needs``, ``waiting``)."""

from __future__ import annotations

from typing import TYPE_CHECKING

import pytest

from tutor.curriculum import needs
from tutor.curriculum.advance import fold_and_advance
from tutor.curriculum.errors import RequestError
from tutor.curriculum.records import Module, ref_list
from tutor.curriculum.subject_store import plan_json
from tutor.tests._cur import make_ctx, module, subject

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.curriculum.context import Context


def _two(tmp_path: Path, lean: list[Module]) -> Context:
    """Subject ``lean`` (``lean``'s modules) and ``car`` (a, b, c; a locked)."""
    ctx, _ = make_ctx(tmp_path)
    subject(ctx, "lean", modules=lean)
    subject(ctx, modules=[module("a"), module("b", "a"), module("c", "b")])
    return ctx


def _mod(ctx: Context, subj: str, mid: str) -> Module:
    plan = ctx.subjects.plan(subj)
    assert plan is not None
    found = plan.module(mid)
    assert found is not None
    return found


def _first(ctx: Context) -> dict[str, object]:
    plan = ctx.subjects.plan("car")
    assert plan is not None
    first: dict[str, object] = plan_json(plan)["modules"][0]
    return first


def test_a_module_waits_for_another_subjects_module(tmp_path: Path) -> None:
    lean = [module("tactics", status="ready"), module("x", "tactics"), module("y", "x")]
    ctx = _two(tmp_path, lean)
    needs.add(ctx, "car", "a", "lean/tactics")
    needs.add(ctx, "car", "a", "lean/tactics")  # once
    assert _mod(ctx, "car", "a").needs == ["lean/tactics"]
    assert _mod(ctx, "car", "a").waiting == ["lean/tactics"]
    assert fold_and_advance(ctx)["generate"] == []  # a stays locked
    assert "waiting" in _first(ctx)
    mods = [module("tactics", status="mastered"), module("x", "tactics")]
    mods.append(module("y", "x"))
    subject(ctx, "lean", modules=mods)
    out = fold_and_advance(ctx)
    assert "car" in out["changed"]
    assert ["car", "a"] in out["generate"]
    assert ["lean", "x"] in out["generate"]
    assert _mod(ctx, "car", "a").waiting == []
    assert "waiting" not in _first(ctx)


def test_a_whole_subject_and_what_is_gone(tmp_path: Path) -> None:
    lean = [module("p", status="mastered"), module("q", status="ready"), module("r")]
    ctx = _two(tmp_path, lean)
    needs.add(ctx, "car", "a", "lean")
    needs.add(ctx, "car", "b", "gone-subject")
    needs.add(ctx, "car", "c", "lean/gone-module")
    assert _mod(ctx, "car", "a").waiting == ["lean"]
    assert _mod(ctx, "car", "b").waiting == []
    assert _mod(ctx, "car", "c").waiting == []
    with pytest.raises(RequestError, match="no module"):
        needs.add(ctx, "car", "nope", "lean")
    with pytest.raises(RequestError, match="unknown subject"):
        needs.add(ctx, "no-subject", "a", "lean")


@pytest.mark.parametrize("raw", ["lean", ["a/b/c"], ["Bad Id"], [1], ["x", "x"]])
def test_bad_refs_are_refused(raw: object) -> None:
    with pytest.raises(RequestError):
        ref_list(raw, "needs")
