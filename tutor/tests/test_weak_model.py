# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Free and local turns: the prompt's rules, the repairs, the unchecked marks.

``DOCS-free-model-review-2026-12.md``: the free and local models sent empty
check objects, graded checks nobody posed and ended cards without a passed
check; a card a local model taught was never re-checked by Claude.
"""

from __future__ import annotations

import asyncio
import json
from typing import TYPE_CHECKING, Any

from claude_agent_sdk import ClaudeAgentOptions

from tutor import backend_mode, local_session, weak_model
from tutor.conversation import CheckState
from tutor.curriculum.eventlog import FREE, LOCAL, UNCHECKED
from tutor.engine import Engine
from tutor.local_session import FallbackSession
from tutor.relay import phases
from tutor.store import Store
from tutor.tests._cur import T0, card, make_ctx, module, subject
from tutor.tests._fakes import FakeSession, ManualClock, turn

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.curriculum.context import Context
    from tutor.models import TutorTurn
    from tutor.session import TutorSession

ASK = {"question": "Why is thing 1 a thing?", "concept": "thing"}
PASS = {"passed": True, "feedback": "right"}


def _ctx(root: Path) -> Context:
    ctx, _ = make_ctx(root)
    found = {f"c{i}": card("a", i) for i in range(2)}
    subject(ctx, modules=[module("a", status="ready", cards=2)], found=found)
    return ctx


def _engine(root: Path, backend: str, *replies: TutorTurn) -> Engine:
    fake = FakeSession(*replies)
    fake.backend = backend

    def factory(prompt: str) -> TutorSession:
        del prompt
        return fake

    return Engine(
        store=Store(root), now=ManualClock(T0 / 1000), session_factory=factory
    )


def _rows(root: Path, engine: Engine) -> list[dict[str, Any]]:
    path = root / "sessions" / f"{engine.session_id}.jsonl"
    lines = path.read_text(encoding="utf-8").splitlines()
    return [r for r in map(json.loads, lines) if r["type"] == "tutor"]


def _marks(ctx: Context) -> list[tuple[str, str]]:
    return [(e["c"], e.get("src", "")) for e in ctx.log.read() if e["k"] == UNCHECKED]


def test_normalise_drops_empty_checks_and_grades_of_nothing() -> None:
    logged: dict[str, Any] = {
        "check": {"question": "", "concept": ""},
        "check_result": {"passed": True, "feedback": "ok"},
    }
    message = dict(logged)
    fixed = weak_model.normalise(logged, message, CheckState(open=False))
    assert fixed == ["empty check", "grade with no open check"]
    assert logged["check"] is None
    assert message["check"] is None
    assert message["check_result"] is None
    assert logged["check_result_dropped"] == {"passed": True, "feedback": "ok"}


def test_normalise_drops_an_empty_failed_grade_and_keeps_a_real_one() -> None:
    empty: dict[str, Any] = {
        "check": None,
        "check_result": {"passed": False, "feedback": ""},
    }
    page = dict(empty)
    assert weak_model.normalise(empty, page, CheckState(open=True)) == ["empty grade"]
    assert page["check_result"] is None
    real: dict[str, Any] = {"check": None, "check_result": PASS}
    assert weak_model.normalise(real, dict(real), CheckState(open=True)) == []
    assert real["check_result"] == PASS


def test_normalise_drops_a_check_re_posed_with_its_own_pass() -> None:
    state = CheckState(open=True, concept="FIFO")
    again: dict[str, Any] = {
        "check": {"question": "What does FIFO stand for?", "concept": "fifo "},
        "check_result": PASS,
    }
    page = dict(again)
    fixed = weak_model.normalise(again, page, state)
    assert fixed == ["check re-posed with its pass"]
    assert again["check"] is None
    assert page["check"] is None
    assert again["check_dropped"]["concept"] == "fifo "
    fresh: dict[str, Any] = {
        "check": {"question": "Why a head index?", "concept": "head index"},
        "check_result": PASS,
    }
    assert weak_model.normalise(fresh, dict(fresh), state) == []
    assert fresh["check"] is not None


def test_the_rules_go_last_in_free_and_local_prompts_only() -> None:
    token = backend_mode.FREE.set(True)
    try:
        free = local_session.tutor_session("SYS")
    finally:
        backend_mode.FREE.reset(token)
    prompt = str(free._options.system_prompt)
    assert prompt.startswith("SYS")
    assert prompt.endswith(weak_model.ADDENDUM)
    claude = local_session.tutor_session("SYS")
    assert isinstance(claude, FallbackSession)
    assert claude._options.system_prompt == "SYS"
    assert claude._system == "SYS" + weak_model.ADDENDUM  # the local model's copy
    local = FallbackSession(ClaudeAgentOptions(system_prompt="X"), chat=lambda *_: None)
    assert local.backend == weak_model.CLAUDE


def test_the_relay_gives_its_free_sessions_the_rules_too() -> None:
    make = phases.session_factory(phases.PhaseSink())
    token = backend_mode.FREE.set(True)
    try:
        free = make("SYS")
    finally:
        backend_mode.FREE.reset(token)
    assert str(free._options.system_prompt).endswith(weak_model.ADDENDUM)
    claude = make("SYS")
    assert weak_model.ADDENDUM not in str(claude._options.system_prompt)


def test_a_free_card_done_without_a_passed_check_does_not_end_it(
    tmp_path: Path,
) -> None:
    ctx = _ctx(tmp_path)
    engine = _engine(
        tmp_path,
        weak_model.FREE,
        turn("Thing 0.", check={"question": "", "concept": ""}),
        turn("That card is done!", card_done=True),
    )
    asyncio.run(engine.start(subject="car"))
    asyncio.run(engine.reply("ok"))
    rows = _rows(tmp_path, engine)
    assert [r["backend"] for r in rows] == ["free", "free"]
    assert rows[0]["turn"]["check"] is None
    assert rows[0]["turn"]["weak_repairs"] == ["empty check"]
    assert rows[1]["turn"]["card_done"] is False
    assert rows[1]["turn"]["card_done_weak"] is True
    assert not engine.state()["card_done"]
    assert not ctx.fold().card("car", "c0").taught


def test_a_free_card_done_after_a_passed_typed_check_ends_it(tmp_path: Path) -> None:
    ctx = _ctx(tmp_path)
    engine = _engine(
        tmp_path,
        weak_model.FREE,
        turn("Thing 0.", check=ASK),
        turn("Right.", check_result=PASS, card_done=True),
    )
    token = backend_mode.FREE.set(True)
    try:
        asyncio.run(engine.start(subject="car"))
        asyncio.run(engine.reply("Because it is thing zero, which every thing is."))
    finally:
        backend_mode.FREE.reset(token)
    assert engine.state()["card_done"]
    assert _marks(ctx) == [("c0", FREE)]


def test_claude_turns_are_tagged_and_untouched(tmp_path: Path) -> None:
    _ctx(tmp_path)
    engine = _engine(tmp_path, weak_model.CLAUDE, turn("Done.", card_done=True))
    asyncio.run(engine.start(subject="car"))
    rows = _rows(tmp_path, engine)
    assert rows[0]["backend"] == "claude"
    assert "weak_repairs" not in rows[0]["turn"]
    assert engine.state()["card_done"]


def test_mark_done_after_local_turns_marks_the_card_unchecked(tmp_path: Path) -> None:
    ctx = _ctx(tmp_path)
    engine = _engine(tmp_path, weak_model.LOCAL, turn("Thing 0."), turn("More."))
    asyncio.run(engine.start(subject="car"))
    asyncio.run(engine.reply("hm"))
    asyncio.run(engine.set_card_done("c0", done=True, subject="car"))
    assert _marks(ctx) == [("c0", LOCAL)]
    assert ctx.fold().card("car", "c0").unchecked


def test_mark_done_after_claude_turns_marks_nothing(tmp_path: Path) -> None:
    ctx = _ctx(tmp_path)
    engine = _engine(tmp_path, weak_model.CLAUDE, turn("Thing 0."))
    asyncio.run(engine.start(subject="car"))
    asyncio.run(engine.set_card_done("c0", done=True, subject="car"))
    assert _marks(ctx) == []


def test_local_cards_follow_the_card_of_each_row(tmp_path: Path) -> None:
    path = tmp_path / "s.jsonl"
    rows = [
        {"type": "start", "card": "a"},
        {"type": "tutor", "backend": "claude"},
        {"type": "next_card", "card": "b"},
        {"type": "tutor", "backend": "local"},
        {"type": "next_card", "card": "c"},
        {"type": "tutor"},
    ]
    path.write_text(
        "\n".join(json.dumps(r) for r in rows) + "\nnot json\n", encoding="utf-8"
    )
    assert weak_model.local_cards(path) == {"b"}
    assert weak_model.local_cards(tmp_path / "missing.jsonl") == set()
