# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The due gate (kuhy, 2026-12-06, every subject since 2026-12-13).

A finished subject's (``meta.status`` ``completed``) due cards come first in
the review queue, and while any subject's card is due (``DOCS-contract-
retained.md``) no subject opens a new card: the
pick, Next, an explicit card, a resumed session on an untaught card and read
mode all wait; the refusal names the cards (``gate_cards``, as
``subject/card`` keys) so the app reviews them inline. Reviews, re-teaching a
taught card and a live session's replies are never held.
"""

from __future__ import annotations

import asyncio
from dataclasses import replace
import json
from pathlib import Path
from typing import TYPE_CHECKING, Any

import pytest

from tutor import read_mode
from tutor.curriculum import phase_gate, retained
from tutor.curriculum.archive import subject_event
from tutor.curriculum.errors import LOCKED, NO_CARD_LEFT, RequestError
from tutor.curriculum.eventlog import ARCHIVE
from tutor.curriculum.fold import fold
from tutor.curriculum.source import SubjectSource, source_for
from tutor.drill import Drill
from tutor.engine import Engine
from tutor.store import Store
from tutor.tests._cur import T0, D, H, card, make_ctx, module, review, subject, taught
from tutor.tests._fakes import FakeSession, ManualClock, turn

if TYPE_CHECKING:
    from collections.abc import Callable

    from tutor.curriculum.context import Context
    from tutor.curriculum.records import CardRec

_VECTORS = (
    Path(__file__).resolve().parents[2] / "contract" / "retained_queue_vectors.json"
)
_CASES: list[dict[str, Any]] = json.loads(_VECTORS.read_text())
TASTE = "taste"


@pytest.mark.parametrize("case", _CASES, ids=[c["name"] for c in _CASES])
def test_the_queue_matches_the_shared_vectors(case: dict[str, Any]) -> None:
    """``retained.queue`` gives the app's ``reviewQueue`` order, exactly."""
    cards: dict[str, dict[str, CardRec]] = {
        name: {
            cid: card("m", i, rev=info["rev"], suspended=info["suspended"])
            for i, (cid, info) in enumerate(spec["cards"].items(), start=1)
        }
        for name, spec in case["subjects"].items()
    }
    done = {n for n, s in case["subjects"].items() if s["status"] == retained.RETAINED}
    folded = fold(case["events"])
    for check in case["checks"]:
        assert retained.queue(cards, done, folded, check["now"]) == check["queue"]
        mine = {n: c for n, c in cards.items() if n in done}
        assert retained.queue(mine, done, folded, check["now"]) == check["retained"]


def _two(root: Path, *, taste_at: int = T0 - 3 * D) -> Context:
    """``car`` (a: a1 a2, b: b1) and the finished ``taste`` (x taught at ``taste_at``)."""
    ctx, _ = make_ctx(root)
    found = {"a1": card("a", 1), "a2": card("a", 2), "b1": card("b", 1)}
    mods = [module("a", status="ready"), module("b", status="ready")]
    subject(ctx, modules=mods, found=found)
    done = [module("t", status="mastered")]
    subject(ctx, TASTE, modules=done, found={"x": card("t", 1)}, status="completed")
    taught(ctx, TASTE, "x", taste_at, 9)
    return ctx


def _due(ctx: Context) -> int:
    state = ctx.fold().card(TASTE, "x").fsrs_state()
    assert state is not None
    return int(state["due"])


def _refused(call: Callable[[], object]) -> RequestError:
    with pytest.raises(RequestError) as err:
        call()
    return err.value


def test_hold_lists_every_due_card_the_finished_subjects_first(tmp_path: Path) -> None:
    ctx = _two(tmp_path)
    taught(ctx, "car", "a1", T0 - 4 * D, 1)  # due before x, but car is not finished
    held = retained.hold(ctx, ctx.fold(), T0)
    assert held.cards == ("taste/x", "car/a1")
    assert held.due_at == _due(ctx)
    assert held.held
    assert retained.subjects(ctx) == [TASTE]
    assert not retained.hold(ctx, ctx.fold(), T0 - 3 * D).held  # not due yet


def test_an_archived_finished_subject_holds_nothing(tmp_path: Path) -> None:
    ctx = _two(tmp_path)
    ctx.log.append([subject_event(ARCHIVE, TASTE, dev=ctx.device, at=T0 - D)])
    assert retained.subjects(ctx) == []
    assert retained.hold(ctx, ctx.fold(), T0) == retained.NOT_HELD


def test_the_next_card_waits_for_the_finished_subjects_reviews(tmp_path: Path) -> None:
    ctx = _two(tmp_path)
    src = source_for(Store(tmp_path), ctx, "car")
    err = _refused(lambda: src.pick(None))
    assert err.code == NO_CARD_LEFT
    assert err.extra["gate_cards"] == ["taste/x"]
    assert err.extra["gate_unchecked"] == []
    assert err.extra["retained_due"] == 1
    assert err.extra["next"] == "reviews_due"
    assert err.extra["due_at"] == _due(ctx)
    assert err.extra["subject_id"] == "car"
    assert "review the 1 due card first" in err.message
    review(ctx, TASTE, "x", T0, 3)  # passed on the phone: the card opens
    assert src.pick(None).id == "a1"


def test_a_started_module_waits_too(tmp_path: Path) -> None:
    ctx = _two(tmp_path, taste_at=T0)
    taught(ctx, "car", "a1", T0 - 40 * D, 1)  # long due: the subject's own card
    src = source_for(Store(tmp_path), ctx, "car")
    err = _refused(lambda: src.pick(None))  # x is not due yet; a1 holds alone
    assert err.extra["gate_cards"] == ["car/a1"]
    assert err.extra["retained_due"] == 1
    review(ctx, "car", "a1", T0, 3)
    assert src.pick(None).id == "a2"
    late = source_for(Store(tmp_path), _at(ctx, T0 + 3 * D), "car")
    err = _refused(lambda: late.pick(None))
    assert err.extra["gate_cards"][0] == "taste/x"  # the finished subject first


def _at(ctx: Context, now: int) -> Context:
    """``ctx`` with its clock at ``now``."""
    return replace(ctx, clock=lambda: now)


def test_both_gates_list_their_cards_retained_first(tmp_path: Path) -> None:
    ctx = _two(tmp_path)
    taught(ctx, "car", "a1", T0 - H, 1)
    taught(ctx, "car", "a2", T0 - H + 1, 2)
    src = source_for(Store(tmp_path), ctx, "car")
    err = _refused(lambda: src.pick(None))  # b1: module b not started
    assert err.extra["gate_cards"] == ["taste/x", "a1", "a2"]
    late = _at(ctx, T0 + 30 * D)  # a1/a2 due too: listed once, as bare ids
    assert "car/a1" in retained.hold(late, late.fold(), T0 + 30 * D).cards
    err = _refused(lambda: source_for(Store(tmp_path), late, "car").pick(None))
    assert err.extra["gate_cards"] == ["taste/x", "a1", "a2"]
    assert err.extra["retained_due"] == 1
    assert err.extra["next"] == "reviews_due"
    assert err.extra["retained_due"] == 1


def test_nothing_left_to_teach_is_not_the_retained_gate(tmp_path: Path) -> None:
    ctx = _two(tmp_path)
    for i, cid in enumerate(["a1", "a2", "b1"], start=1):
        taught(ctx, "car", cid, T0 - H + i, i)
        review(ctx, "car", cid, T0 - H + 10 + i, 3)
    src = source_for(Store(tmp_path), ctx, "car")
    err = _refused(lambda: src.pick(None))
    assert err.code == NO_CARD_LEFT
    assert "retained_due" not in err.extra
    assert err.extra["gate_cards"] == []


def test_an_explicit_new_card_is_locked_a_taught_one_is_free(tmp_path: Path) -> None:
    ctx = _two(tmp_path)
    taught(ctx, "car", "a1", T0 - H, 1)
    src = source_for(Store(tmp_path), ctx, "car")
    err = _refused(lambda: src.pick("a2"))
    assert err.code == LOCKED
    assert err.extra["gate_cards"] == ["taste/x"]
    assert err.extra["retained_due"] == 1
    assert err.extra["next"] == "reviews_due"
    assert err.extra["due_at"] == _due(ctx)
    assert "waits" in err.message
    err = _refused(lambda: src.pick("b1"))  # a new module: its gate too
    assert err.extra["gate_cards"] == ["taste/x", "a1"]
    assert src.pick("a1").id == "a1"  # re-teaching a taught card is free


def test_a_tutor_switch_inside_a_live_session_is_never_held(tmp_path: Path) -> None:
    """``opened`` (deck edits §2): the gate applies when a session starts."""
    ctx = _two(tmp_path)
    taught(ctx, "car", "a1", T0 - H, 1)
    src = source_for(Store(tmp_path), ctx, "car")
    assert src.pick("a2", opened="a").id == "a2"  # e.g. a just-made prereq
    err = _refused(lambda: src.pick("b1", opened="a"))  # another module's gate
    assert err.code == LOCKED
    assert err.extra["gate_cards"] == ["a1"]
    assert _refused(lambda: src.pick("a2")).extra["gate_cards"] == ["taste/x"]


def test_hold_new_refuses_only_an_untaught_card_while_held(tmp_path: Path) -> None:
    ctx = _two(tmp_path, taste_at=T0)
    taught(ctx, "car", "a1", T0 - H, 1)
    src = SubjectSource(Store(tmp_path), ctx, "car")
    src.hold_new("a2")  # x not due: nothing held
    late = SubjectSource(Store(tmp_path), _at(ctx, T0 + 3 * D), "car")
    late.hold_new("a1")  # taught: free
    assert _refused(lambda: late.hold_new("a2")).code == LOCKED


def _engine(root: Path, clock: ManualClock, fake: FakeSession) -> Engine:
    return Engine(store=Store(root), now=clock, session_factory=lambda _: fake)


def test_engine_next_resume_and_continue_wait_replies_do_not(tmp_path: Path) -> None:
    _two(tmp_path, taste_at=T0)
    clock = ManualClock(T0 / 1000)
    live = _engine(tmp_path, clock, FakeSession(turn(), turn("Go on.")))
    asyncio.run(live.start(subject="car"))
    path = min((tmp_path / "sessions").glob("*.jsonl"))
    clock.advance(3 * D / 1000)  # x falls due
    state = asyncio.run(live.reply("an answer"))  # the live card goes on
    assert state["messages"][-1]["text"] == "Go on."
    err = _refused(lambda: asyncio.run(live.next_card()))
    assert err.extra["gate_cards"] == ["taste/x"]
    again = _engine(tmp_path, clock, FakeSession())
    err = _refused(lambda: asyncio.run(again.resume_session(path)))
    assert err.code == LOCKED
    assert err.extra["gate_cards"] == ["taste/x"]
    assert _refused(lambda: asyncio.run(again.continue_subject("car"))).code == LOCKED
    assert again.resume_path(path)  # a restart still restores the live session
    review(again.ctx, TASTE, "x", int(clock() * 1000), 3)
    other = _engine(tmp_path, clock, FakeSession())
    assert asyncio.run(other.continue_subject("car"))


def test_hold_resume_skips_what_it_cannot_read(tmp_path: Path) -> None:
    ctx = _two(tmp_path)
    store = Store(tmp_path)
    missing = tmp_path / "none.jsonl"
    missing.write_text("", encoding="utf-8")
    phase_gate.hold_resume(source_for(store, ctx, "car"), missing)  # no state


def test_read_mode_reads_nothing_while_held(tmp_path: Path) -> None:
    ctx = _two(tmp_path)
    run = read_mode.ReadMode(Store(tmp_path), ctx)
    assert run.next(None, T0 / 1000) == {"empty": True, "retained_due": 1}
    assert run.pending is None
    review(ctx, TASTE, "x", T0, 3)
    assert run.next(None, T0 / 1000)["card"]["id"] == "a1"


def test_the_drill_asks_a_finished_subjects_due_card_first(tmp_path: Path) -> None:
    ctx = _two(tmp_path)
    taught(ctx, "car", "a1", T0 - 10 * D, 1)  # due long before x
    run = Drill(Store(tmp_path), ctx)
    assert run.next(None, T0 / 1000)["card"]["id"] == "x"
    assert run.next(None, (T0 - 2 * D) / 1000)["card"]["id"] == "a1"  # x not due


LC = "leetcode-easy-algorithms-in-typescript"


def test_a_leetcode_subject_waits_only_for_its_own_due_cards(tmp_path: Path) -> None:
    """kuhy, 2026-12-13: "leetcode is only leetcode" (``theory_phase.GATED``)."""
    ctx = _two(tmp_path)  # taste/x is due
    found = {"l1": card("l", 1), "l2": card("l", 2)}
    subject(ctx, LC, modules=[module("l", status="ready")], found=found)
    assert retained.hold(ctx, ctx.fold(), T0).held  # any other subject: held
    assert not retained.hold(ctx, ctx.fold(), T0, LC).held
    SubjectSource(Store(tmp_path), ctx, LC).hold_new("l2")  # not held
    taught(ctx, LC, "l1", T0 - 40 * D, 3)
    own = retained.hold(ctx, ctx.fold(), T0, LC)
    assert own.cards == (f"{LC}/l1",)  # its own due card still holds it
    assert "car/a1" not in own.cards
    others = retained.hold(ctx, ctx.fold(), T0)  # and it never holds car
    assert f"{LC}/l1" not in others.cards
    assert others.cards == ("taste/x",)
