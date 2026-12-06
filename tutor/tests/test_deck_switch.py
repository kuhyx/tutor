# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The structure ops in a session: applied after the turn, the switch (deck-edits §2).

Live 2026-12-06: the learner asked for basic cards on two terms; the tutor
said it would adjust and edited nothing, then claimed it could not order the
deck. A ``prereq`` now lands in the same turn and the session moves to it.
"""

from __future__ import annotations

import asyncio
from typing import TYPE_CHECKING

import pytest

from tutor import edit_flow
from tutor.card_requests import CardEdit, SplitPart
from tutor.curriculum import card_ops, card_rules, quality_judge
from tutor.curriculum import pick as picking
from tutor.curriculum.errors import LOCKED, RequestError
from tutor.done_refusal import Settled
from tutor.tests._cur import T0, H, taught
from tutor.tests._fakes import FakeSession, turn
from tutor.tests.test_card_ops import car_subject
from tutor.tests.test_card_split import KIND_B, KIND_F
from tutor.tests.test_engine_card_edits import _car, _engine, _events
from tutor.tests.test_gate_unchecked import _view

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.engine import Engine

PISTON = "https://en.wikipedia.org/wiki/Piston"
BASIC = SplitPart(KIND_F, KIND_B, PISTON, "component of reciprocating engines")
BASIC_ID = "what-kind-of-engine-has-a-piston"
PREREQ = CardEdit("prereq", into=(BASIC,), reason="the learner lacks the term")


@pytest.fixture
def offline(monkeypatch: pytest.MonkeyPatch) -> None:
    """No page fetch and no rule-judge model call: every new card passes."""
    monkeypatch.setattr(card_rules, "source_problem", lambda *_a: None)
    excerpt = "a piston is a component of reciprocating engines in cars"
    monkeypatch.setattr(card_ops, "quoted", lambda *_a: excerpt)
    monkeypatch.setattr(
        quality_judge, "judge", lambda _c, _a, cards, *_r: {c: [] for c in cards}
    )


def _taught(engine: Engine) -> set[str]:
    return engine.ctx.fold().taught_ids("car")


# apply_edits


def test_next_refusals(tmp_path: Path) -> None:
    ctx, _ = car_subject(tmp_path)

    def shut(cid: str) -> None:
        raise RequestError(LOCKED, f"{cid} is locked")

    for edit in (CardEdit("next"), CardEdit("next", card="a1")):
        done = edit_flow.apply_edits(ctx, "car", "a1", (edit,))
        assert done.refusals == [
            "next a1: next needs a card other than the one being taught"
        ]
    done = edit_flow.apply_edits(ctx, "car", "a1", (CardEdit("next", card="b1"),), shut)
    assert (done.refusals, done.leave) == (["next b1: b1 is locked"], None)
    done = edit_flow.apply_edits(ctx, "car", "a1", (CardEdit("next", card="a3"),))
    assert done.notices == ["Left for later: What is thing 1 of a?"]
    assert done.notice_kinds == ["next"]
    assert done.leave is not None
    assert (done.leave.to, done.leave.hold) == ("a3", False)


def test_a_hold_outlives_a_later_next(tmp_path: Path) -> None:
    ctx, _ = car_subject(tmp_path)
    edits = (CardEdit("requires", ids=("a3",)), CardEdit("next", card="a4"))
    done = edit_flow.apply_edits(ctx, "car", "a2", edits)
    assert done.leave is not None
    assert (done.leave.to, done.leave.hold) == ("a4", True)
    assert done.notice_kinds == ["requires", "next"]


def test_requires_and_move_notices(tmp_path: Path) -> None:
    ctx, _ = car_subject(tmp_path)
    taught(ctx, "car", "a1", T0)
    edits = (
        CardEdit("requires", card="b1", ids=("a3",)),  # not the live card: stays
        CardEdit("requires", ids=("a1",)),  # a1 is taught: nothing owed
        CardEdit("move", card="a4", before="a3"),
    )
    done = edit_flow.apply_edits(ctx, "car", "a2", edits)
    assert done.notices == [
        "Prerequisites set: What is thing 1 of b?",
        "Prerequisites set: What is thing 2 of a?",
        "Card moved: What is thing 4 of a?",
    ]
    assert done.notice_kinds == ["requires", "requires", "moved"]
    assert (done.refusals, done.leave) == ([], None)


def test_kept_open_drops_only_a_held_done() -> None:
    notice = edit_flow.Notice("n", "next")
    done = Settled(turn(card_done=True))
    assert edit_flow.kept_open(done, None) is done
    assert edit_flow.kept_open(done, edit_flow.Leave(notice, "x")) is done
    held = edit_flow.kept_open(done, edit_flow.Leave(notice, "x", hold=True))
    assert held.turn.card_done is False
    open_ = Settled(turn())
    assert edit_flow.kept_open(open_, edit_flow.Leave(notice, "x", hold=True)) is open_


# the pick


def test_the_live_module_counts_as_started(tmp_path: Path) -> None:
    ctx, view = _view(tmp_path)
    with pytest.raises(RequestError):
        picking.pick(view, ctx.fold(), "b1", T0 + H + 9)
    assert picking.explicit(view, ctx.fold(), "b1", T0 + H + 9, "b")[0] == "b1"


# the engine


@pytest.mark.usefixtures("offline")
def test_a_prereq_switches_and_comes_back(tmp_path: Path) -> None:
    _car(tmp_path)
    fake = FakeSession(
        turn("What do you know about thing 0?"),
        turn(
            "Basics first: we switch, then come back.",
            card_edits=(PREREQ,),
            card_done=True,
        ),
        turn("What kind of engine has a piston?"),
        turn("Right.", card_done=True),
        turn("Back to thing 0."),
    )
    engine = _engine(tmp_path, fake)
    asyncio.run(engine.start(subject="car"))
    first = engine.session_id
    asyncio.run(engine.reply("what is a piston even? make a separate card"))
    assert engine.card is not None
    assert engine.card.id == BASIC_ID
    assert engine.messages[0]["notices"] == [
        "Prerequisites first (1): What is thing 0 of a?"
    ]
    assert engine.messages[0]["notice_kinds"] == ["prereq"]
    cards = engine.ctx.subjects.cards("car")
    assert cards["c0"].requires == [BASIC_ID]
    assert "c0" not in _taught(engine)  # the turn's card_done was dropped
    old = _events(tmp_path, first)
    assert [e["type"] for e in old][-2:] == ["next_card", "stop"]
    assert old[-3]["turn"]["card_done"] is False
    asyncio.run(engine.reply("a reciprocating one"))
    assert BASIC_ID in _taught(engine)
    asyncio.run(engine.next_card())
    assert engine.card is not None
    assert engine.card.id == "c0"


@pytest.mark.usefixtures("offline")
def test_a_follow_up_still_switches(tmp_path: Path) -> None:
    _car(tmp_path)
    fake = FakeSession(
        turn("What do you know about thing 0?"),
        turn("Done.", card_done=True),
        turn("Here is a basics card first.", card_edits=(PREREQ,)),
        turn("What kind of engine has a piston?"),
    )
    engine = _engine(tmp_path, fake)
    asyncio.run(engine.start(subject="car"))
    asyncio.run(engine.reply("a thing"))
    assert "c0" in _taught(engine)
    asyncio.run(engine.reply("wait, I still don't get pistons"))
    assert engine.card is not None
    assert engine.card.id == BASIC_ID


def test_next_switches_and_keeps_the_done(tmp_path: Path) -> None:
    _car(tmp_path)
    nxt = CardEdit("next", card="c3")
    fake = FakeSession(
        turn("What do you know about thing 0?"),
        turn("Done; thing 3 next.", card_edits=(nxt,), card_done=True),
        turn("What do you know about thing 3?"),
    )
    engine = _engine(tmp_path, fake)
    asyncio.run(engine.start(subject="car"))
    asyncio.run(engine.reply("I know it, go to thing 3"))
    assert engine.card is not None
    assert engine.card.id == "c3"
    assert "c0" in _taught(engine)
    assert engine.messages[0]["notices"] == ["Left for later: What is thing 0 of a?"]


def test_a_refused_switch_falls_back_to_the_next_pick(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    _car(tmp_path)
    fake = FakeSession(
        turn("What do you know about thing 0?"),
        turn("Thing 3 first.", card_edits=(CardEdit("requires", ids=("c3",)),)),
        turn("What do you know about thing 1?"),
    )
    engine = _engine(tmp_path, fake)
    asyncio.run(engine.start(subject="car"))
    real = engine.source.pick

    def pick(card_id: str | None, skip: str = "", **kw: str) -> object:
        if card_id == "c3":  # a race since the edit: c3 cannot open now
            raise RequestError(LOCKED, "c3 is locked")
        return real(card_id, skip, **kw)

    monkeypatch.setattr(engine.source, "pick", pick)
    asyncio.run(engine.reply("I need thing 3 first"))
    assert engine.card is not None
    assert engine.card.id == "c1"
    assert engine.ctx.subjects.cards("car")["c0"].requires == ["c3"]
