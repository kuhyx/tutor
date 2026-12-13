# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A flag's big ask puts a module before another one (``plan_insert``)."""

from __future__ import annotations

from typing import TYPE_CHECKING, Any

import pytest

from tutor.curriculum.errors import RequestError
from tutor.curriculum.plan_insert import insert_before
from tutor.tests._cur import make_ctx, subject

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.curriculum.context import Context

ALL = ["a", "b", "c"]


def _ctx(tmp_path: Path, **kw: Any) -> Context:
    ctx, _ = make_ctx(tmp_path)
    subject(ctx, **kw)
    return ctx


def test_a_finished_subject_is_active_again(tmp_path: Path) -> None:
    ctx = _ctx(tmp_path, status="completed")
    assert (
        insert_before(ctx, "car", "c", ("Gears", "What a gear does."), ALL) == "gears"
    )
    plan = ctx.subjects.plan("car")
    assert plan is not None
    assert [m.id for m in plan.modules] == ["a", "b", "gears", "c"]
    assert plan.modules[3].requires == ["b", "gears"]
    assert plan.history[-1]["comment"] == "a flag asked for gears before c"
    assert ctx.subjects.need_meta("car").status == "active"
    again = insert_before(ctx, "car", "c", ("Gears", "More."), [*ALL, "gears"])
    assert again == "gears-2"


def test_a_draft_plan_takes_no_insert(tmp_path: Path) -> None:
    ctx = _ctx(tmp_path, plan_status="draft", status="draft")
    with pytest.raises(RequestError, match="no approved plan"):
        insert_before(ctx, "car", "a", ("Gears", ""), ALL)
