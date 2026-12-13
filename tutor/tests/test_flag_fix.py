# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A flagged card is fixed from its flag reasons (``flag_fix``)."""

from __future__ import annotations

import json
from typing import TYPE_CHECKING, Any

import pytest

from tutor.curriculum import flag_fix, flag_scan, lean_check, plan_insert, plan_ops
from tutor.curriculum.errors import RequestError
from tutor.curriculum.redraft import run
from tutor.tests._cur import module, subject
from tutor.tests._redraft import car
from tutor.tests.test_flag_scan import flag

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.curriculum.context import Context

QUOTE = "the piston turns the crank"


def reply(**over: Any) -> dict[str, Any]:
    """A fix reply: by default the card's new text and nothing else."""
    base: dict[str, Any] = {
        "front": "What does the piston turn in an engine?",
        "back": "The crank shaft.",
        "code": "",
        "source": "",
        "quote": "",
        "before": [],
        "requires": [],
        "note": "clearer front",
        "module": {"title": "", "summary": ""},
        "subject": {"id": "", "goal": ""},
    }
    return {**base, **over}


def part(front: str, code: str = "") -> dict[str, str]:
    """A new card to teach before the flagged one."""
    back = "It turns the crank shaft."
    return {"front": front, "back": back, "code": code, "source": "", "quote": QUOTE}


class Draft:
    """The draft tier: pops ``replies``, keeps each prompt, runs ``hook``."""

    def __init__(self, *replies: dict[str, Any] | Exception) -> None:
        self.replies = list(replies)
        self.prompts: list[str] = []
        self.hook: Any = None

    def __call__(self, _system: str, prompt: str, _schema: object) -> dict[str, Any]:
        self.prompts.append(prompt)
        if self.hook is not None:
            self.hook(len(self.prompts))
        got = self.replies.pop(0)
        if isinstance(got, Exception):
            raise got
        return got


def _fix(ctx: Context, draft: Draft, cid: str = "old-1") -> flag_fix.Outcome:
    ctx.draft = draft
    found = flag_scan.of_card(ctx, "car", cid)
    assert found is not None
    return flag_fix.fix(ctx, found)


def _log(ctx: Context) -> list[dict[str, Any]]:
    rows = json.loads((run.root(ctx) / "flag_fixes.json").read_text())
    assert isinstance(rows, list)
    return rows


def test_a_fix_adds_the_cards_first_and_bumps_the_flagged_card(
    tmp_path: Path,
) -> None:
    ctx, _ = car(tmp_path)
    eid = flag(ctx, 1, "old-1")
    new = part("What is a piston?")
    draft = Draft(reply(before=[new], requires=["old-0"]))
    out = _fix(ctx, draft)
    assert (out.ok, out.tries, out.rev, out.eids) == (True, 1, 2, [eid])
    cards = ctx.subjects.cards("car")
    rec, added = cards["old-1"], cards[out.added[0]]
    assert rec.front == "What does the piston turn in an engine?"
    assert rec.requires == ["old-0", out.added[0]] or set(rec.requires) == {
        "old-0",
        out.added[0],
    }
    assert added.front == "What is a piston?"
    assert added.order < rec.order
    assert "r1" in draft.prompts[0]
    assert "old-2" in draft.prompts[0]  # the module's other cards are shown
    assert flag_scan.open_cards(ctx) == []
    assert _log(ctx)[-1]["module"] == ""


def test_a_big_ask_puts_a_new_module_before_the_cards_module(
    tmp_path: Path,
) -> None:
    ctx, _ = car(tmp_path)
    flag(ctx, 1, "old-1")
    ask = {"title": "Engine  basics", "summary": "What an engine's parts are."}
    draft = Draft(reply(module=ask))
    out = _fix(ctx, draft)
    assert (out.ok, out.bigger, out.module) == (True, "Engine basics", "engine-basics")
    plan = ctx.subjects.plan("car")
    assert plan is not None
    assert [m.id for m in plan.modules] == ["engine-basics", "a", "b", "c"]
    assert plan.modules[0].status == "locked"
    assert plan.modules[0].summary == "What an engine's parts are."
    assert plan.modules[1].requires == ["engine-basics"]
    assert '"id": "b"' in draft.prompts[0]  # the subject's modules are shown
    assert _log(ctx)[-1]["module"] == "engine-basics"


def test_a_module_added_meanwhile_sends_the_ask_back(tmp_path: Path) -> None:
    ctx, _ = car(tmp_path)
    flag(ctx, 1, "old-1")
    ask = {"title": "Engine basics", "summary": "Parts."}
    draft = Draft(reply(module=ask), reply())

    def other_fix(n: int) -> None:
        if n == 1:  # a parallel fix (another module) adds its module first
            plan_insert.insert_before(
                ctx, "car", "b", ("Pistons", "P."), ["a", "b", "c"]
            )

    draft.hook = other_fix
    out = _fix(ctx, draft)
    assert (out.ok, out.tries, out.module) == (True, 2, "")
    assert "the plan gained ['Pistons'] meanwhile" in draft.prompts[1]
    plan = ctx.subjects.plan("car")
    assert plan is not None
    assert [m.id for m in plan.modules] == ["a", "pistons", "b", "c"]


def test_lean_errors_go_back_to_the_model(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    ctx, _ = car(tmp_path)
    where = ctx.subjects.dir("car") / "profile.json"
    where.write_text(json.dumps({"code_check": "lean"}))
    flag(ctx, 1, "old-1")
    seen: list[dict[str, str]] = []

    def check(codes: dict[str, str]) -> dict[str, str]:
        seen.append(codes)
        return {"the card": "unknown identifier"} if len(seen) == 1 else {}

    monkeypatch.setattr(lean_check, "check", check)
    draft = Draft(reply(code="theorem bad"), reply(code="theorem good"))
    out = _fix(ctx, draft)
    assert (out.ok, out.tries) == (True, 2)
    assert seen[0] == {"the card": "theorem bad"}
    assert "Lean refused it: the card: unknown identifier" in draft.prompts[1]
    assert ctx.subjects.cards("car")["old-1"].code == "theorem good"


def test_a_flag_that_arrives_during_the_fix_joins_it(tmp_path: Path) -> None:
    ctx, _ = car(tmp_path)
    first = flag(ctx, 1, "old-1")
    draft = Draft(reply(), reply(front="What does the piston turn, in one word?"))
    later: list[str] = []
    draft.hook = lambda n: later.append(flag(ctx, 2, "old-1")) if n == 1 else None
    out = _fix(ctx, draft)
    assert (out.ok, out.tries, out.eids) == (True, 2, [first, later[0]])
    assert "build on your answer" in draft.prompts[1]
    assert "r2" in draft.prompts[1]
    assert flag_scan.open_cards(ctx) == []


def test_refused_every_time_marks_the_flags_tried(tmp_path: Path) -> None:
    ctx, _ = car(tmp_path)
    flag(ctx, 1, "old-1")
    bad = reply(requires=["no-such-card"])
    out = _fix(ctx, Draft(*[bad] * flag_fix.MAX_TRIES))
    assert (out.ok, out.tries) == (False, flag_fix.MAX_TRIES)
    assert "no-such-card" in out.why
    assert ctx.subjects.cards("car")["old-1"].rev == 1
    assert flag_scan.open_cards(ctx) == []  # tried: no loop
    assert _log(ctx)[-1]["ok"] is False


def test_a_model_failure_raises_and_marks_nothing(tmp_path: Path) -> None:
    ctx, _ = car(tmp_path)
    flag(ctx, 1, "old-1")
    with pytest.raises(RequestError):
        _fix(ctx, Draft(RequestError("model_error", "down")))
    assert [f.card for f in flag_scan.open_cards(ctx)] == ["old-1"]


def test_a_subject_ask_makes_the_module_need_it(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    ctx, _ = car(tmp_path)
    subject(ctx, "lean", modules=[module("tactics", status="ready"), module("y")])
    flag(ctx, 1, "old-1")
    draft = Draft(
        reply(subject={"id": "nope", "goal": ""}),  # not listed: back to the model
        reply(subject={"id": "lean/tactics", "goal": ""}),
    )
    out = _fix(ctx, draft)
    assert (out.ok, out.tries, out.needs) == (True, 2, "lean/tactics")
    assert "'nope' is not another subject" in draft.prompts[1]
    assert '"lean"' in draft.prompts[0]  # the other subjects are shown
    plan = ctx.subjects.plan("car")
    assert plan is not None
    assert plan.modules[0].waiting == ["lean/tactics"]
    made: list[str] = []

    def subject_new(body: dict[str, Any], c: Context) -> dict[str, Any]:
        made.append(body["text"])
        subject(c, "lean-4", modules=[module("p"), module("q"), module("r")])
        return {"subject": "lean-4"}

    monkeypatch.setattr(plan_ops, "subject_new", subject_new)
    flag(ctx, 2, "old-2")
    out = _fix(ctx, Draft(reply(subject={"id": "", "goal": "Learn Lean 4"})), "old-2")
    assert (out.ok, out.needs, made) == (True, "lean-4", ["Learn Lean 4"])
    plan = ctx.subjects.plan("car")
    assert plan is not None
    assert plan.modules[0].needs == ["lean/tactics", "lean-4"]


def test_a_subject_added_meanwhile_sends_the_ask_back(tmp_path: Path) -> None:
    ctx, _ = car(tmp_path)
    flag(ctx, 1, "old-1")
    draft = Draft(reply(subject={"id": "", "goal": "Lean"}), reply())
    draft.hook = lambda n: subject(ctx, "lean") if n == 1 else None
    out = _fix(ctx, draft)
    assert (out.ok, out.tries, out.needs) == (True, 2, "")
    assert "new subjects ['lean'] came meanwhile" in draft.prompts[1]
