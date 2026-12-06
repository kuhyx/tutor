# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The structure ops prereq / requires / move and their undo (deck-edits §1, §3)."""

from __future__ import annotations

from typing import TYPE_CHECKING

import pytest

from tutor.curriculum import card_moves, card_ops, card_prereq, card_undo, rules
from tutor.curriculum import pick as picking
from tutor.curriculum.errors import EDIT_REFUSED, RequestError
from tutor.curriculum.subject_store import Change
from tutor.tests._cur import T0, card, module, subject, taught
from tutor.tests.test_card_ops import PAGE, car_subject, refused
from tutor.tests.test_card_split import IDS, KIND, SLIDES, SLIDES_EXCERPT, THING

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.curriculum.context import Context
    from tutor.tests._cur import Fakes


@pytest.fixture
def car(tmp_path: Path) -> tuple[Context, Fakes]:
    ctx, fakes = car_subject(tmp_path)
    fakes.texts[THING] = PAGE
    return ctx, fakes


def _snapshot(ctx: Context) -> dict[str, object]:
    plan = ctx.subjects.plan("car")
    assert plan is not None
    cards = {k: v.to_json() for k, v in ctx.subjects.cards("car").items()}
    return {"cards": cards, "counts": [m.cards for m in plan.modules]}


def _order(ctx: Context, mod: str) -> list[str]:
    found = ctx.subjects.cards("car")
    return [
        k for _, k in sorted((c.order, k) for k, c in found.items() if c.module == mod)
    ]


def _counts(ctx: Context) -> list[int]:
    plan = ctx.subjects.plan("car")
    assert plan is not None
    return [m.cards for m in plan.modules]


# prereq


def test_prereq_slots_new_cards_before_the_card(car: tuple[Context, Fakes]) -> None:
    ctx, _ = car
    rev = ctx.subjects.need_meta("car").rev
    anchor, ids = card_prereq.prereq(ctx, "car", "a2", [KIND, SLIDES])
    assert ids == IDS
    found = ctx.subjects.cards("car")
    assert anchor.front == found["a2"].front
    assert _order(ctx, "a") == ["a1", *IDS, "a2", "a3", "a4"]
    assert found["a2"].requires == IDS  # a2 required nothing before
    assert found["a2"].rev == 1  # no rev bump: a rev bump clears flags
    first, second = found[IDS[0]], found[IDS[1]]
    assert first.tutor == second.tutor == {"added": T0, "prereq_for": "a2"}
    assert (first.origin, first.module, first.requires) == ("edited", "a", [])
    assert second.excerpt == SLIDES_EXCERPT
    assert _counts(ctx) == [6, 2]
    assert ctx.subjects.need_meta("car").rev > rev


def test_prereq_cards_inherit_the_cards_own_requires(
    car: tuple[Context, Fakes],
) -> None:
    ctx, _ = car
    _, ids = card_prereq.prereq(ctx, "car", "b2", [KIND])
    found = ctx.subjects.cards("car")
    assert found[ids[0]].requires == ["a1", "a2"]
    assert found["b2"].requires == ["a1", "a2", ids[0]]
    assert _order(ctx, "b") == ["b1", ids[0], "b2"]


def test_prereq_refusals_change_nothing(car: tuple[Context, Fakes]) -> None:
    ctx, fakes = car
    before = _snapshot(ctx)
    for parts in ([], [KIND, SLIDES, KIND, SLIDES, KIND]):
        err = refused(lambda p=parts: card_prereq.prereq(ctx, "car", "a1", p))
        assert "a prereq makes 1-4 cards" in err.message
    assert (
        "unknown card"
        in refused(lambda: card_prereq.prereq(ctx, "car", "zz", [KIND])).message
    )
    fakes.bad_excerpts.add(SLIDES_EXCERPT)
    err = refused(lambda: card_prereq.prereq(ctx, "car", "a1", [KIND, SLIDES]))
    assert "excerpt check failed" in err.message
    assert _snapshot(ctx) == before
    card_ops.remove(ctx, "car", "a4")
    err = refused(lambda: card_prereq.prereq(ctx, "car", "a4", [KIND]))
    assert "only a live card can be split or get prerequisites" in err.message


def test_prereq_runs_the_add_rules(
    car: tuple[Context, Fakes], monkeypatch: pytest.MonkeyPatch
) -> None:
    ctx, _ = car
    seen: list[dict[str, object]] = []

    def judge(_ctx: Context, body: dict[str, object], card: dict[str, str]) -> None:
        seen.append(body)
        if card["front"] == KIND.front:
            raise RequestError(EDIT_REFUSED, "a duplicate of a1")

    monkeypatch.setattr(card_prereq.card_edit, "check_rules", judge)
    before = _snapshot(ctx)
    err = refused(lambda: card_prereq.prereq(ctx, "car", "a1", [KIND]))
    assert err.message == "a duplicate of a1"
    assert seen == [{"subject": "car", "module": "a", "card": None}]
    assert _snapshot(ctx) == before


def test_removing_one_prereq_card_removes_the_edit(car: tuple[Context, Fakes]) -> None:
    ctx, _ = car
    _, ids = card_prereq.prereq(ctx, "car", "a2", [KIND, SLIDES])
    found = ctx.subjects.cards("car")
    found["a3"].tutor = {"added": T0}  # a plain add: removed alone
    assert card_prereq.edit_of(found, "a3") == ["a3"]
    assert card_prereq.edit_of(found, "zz") == ["zz"]
    found[ids[1]].tutor = {**found[ids[1]].tutor, "added": T0 + 1}  # another edit
    assert card_prereq.edit_of(found, ids[0]) == [ids[0]]
    assert card_undo.card_remove({"subject": "car", "card": ids[1]}, ctx) == {
        "card": ids[1]
    }
    found = ctx.subjects.cards("car")
    assert all(found[i].suspended for i in ids)
    assert all("editor_removed" in found[i].tutor for i in ids)
    assert found["a2"].requires == []
    assert _counts(ctx)[0] == 4
    # a removed card's edit is itself alone
    assert card_prereq.edit_of(found, ids[0]) == [ids[0]]


def test_a_prereq_edit_keeps_its_module_at_three_live_cards(
    car: tuple[Context, Fakes],
) -> None:
    ctx, _ = car
    _, ids = card_prereq.prereq(ctx, "car", "b1", [KIND, SLIDES])
    card_ops.remove(ctx, "car", "b2")
    err = refused(lambda: card_prereq.remove_edit(ctx, "car", ids[0]))
    assert "removing 2 cards would leave module b with 1 live cards" in err.message


def test_after_its_prereqs_are_taught_the_pick_returns(
    car: tuple[Context, Fakes],
) -> None:
    ctx, _ = car
    taught(ctx, "car", "a1", T0)
    _, ids = card_prereq.prereq(ctx, "car", "a2", [KIND, SLIDES])

    def first(at: int) -> str:
        plan = ctx.subjects.plan("car")
        assert plan is not None
        view = rules.View("car", plan, ctx.subjects.cards("car"))
        return picking.pick(view, ctx.fold(), None, at)

    assert first(T0 + 10) == ids[0]
    taught(ctx, "car", ids[0], T0 + 20, 1)
    taught(ctx, "car", ids[1], T0 + 30, 2)
    assert first(T0 + 40) == "a2"


# requires


def test_requires_sets_and_clears(car: tuple[Context, Fakes]) -> None:
    ctx, _ = car
    rec, gained = card_moves.set_requires(ctx, "car", "b2", ["a3", "a1", "a3"])
    assert (rec.requires, gained) == (["a3", "a1"], ["a3"])
    assert rec.tutor["requires_was"] == {"at": T0, "requires": ["a1", "a2"]}
    rec, gained = card_moves.set_requires(ctx, "car", "b2", [])
    assert (ctx.subjects.cards("car")["b2"].requires, gained) == ([], [])
    assert rec.tutor["requires_was"]["requires"] == ["a3", "a1"]


def test_requires_refusals(car: tuple[Context, Fakes]) -> None:
    ctx, _ = car
    before = _snapshot(ctx)

    def why(cid: str, ids: list[str]) -> str:
        return refused(lambda: card_moves.set_requires(ctx, "car", cid, ids)).message

    assert "unknown card 'zz'" in why("zz", [])
    assert "unknown card 'zz'" in why("a1", ["zz"])
    assert "already requires exactly that" in why("b1", ["a1"])
    assert "a1" in why("a1", ["a1"])
    assert "later topic b" in why("a3", ["b1"])
    card_moves.set_requires(ctx, "car", "a2", ["a1"])
    assert "a1" in why("a1", ["a2"])  # a1 -> a2 -> a1
    card_moves.set_requires(ctx, "car", "a2", [])
    card_ops.remove(ctx, "car", "a4")
    assert "a4 is removed" in why("a3", ["a4"])
    assert "a4 is removed" in why("a4", [])
    assert _snapshot(ctx)["counts"] == [3, 2]
    kept = {"a2", "a4"}  # set, cleared, then removed above
    cards = before["cards"]
    assert isinstance(cards, dict)
    now = ctx.subjects.cards("car")
    assert all(now[k].to_json() == v for k, v in cards.items() if k not in kept)


def test_a_forward_edge_elsewhere_is_not_this_edits_problem(
    car: tuple[Context, Fakes],
) -> None:
    ctx, _ = car
    plan = ctx.subjects.plan("car")
    assert plan is not None
    found = ctx.subjects.cards("car")
    found["a4"].requires = ["b1"]  # an old forward edge, not touched
    assert card_moves.forward_problem(found, plan, {"a3"}) == ""
    assert "a4 cannot require b1" in card_moves.forward_problem(found, plan, {"b1"})


def test_restore_reverts_a_requires_edit(car: tuple[Context, Fakes]) -> None:
    ctx, _ = car
    card_moves.set_requires(ctx, "car", "b2", ["a3"])
    assert card_undo.card_restore({"subject": "car", "card": "b2"}, ctx) == {
        "card": "b2"
    }
    rec = ctx.subjects.cards("car")["b2"]
    assert (rec.requires, rec.tutor) == (["a1", "a2"], {})
    assert (
        "nothing to restore"
        in refused(
            lambda: card_undo.card_restore({"subject": "car", "card": "b2"}, ctx)
        ).message
    )


def test_restore_drops_a_since_removed_requirement(car: tuple[Context, Fakes]) -> None:
    ctx, _ = car
    card_moves.set_requires(ctx, "car", "b2", ["a3"])
    card_ops.remove(ctx, "car", "a2")
    card_undo.card_restore({"subject": "car", "card": "b2"}, ctx)
    assert ctx.subjects.cards("car")["b2"].requires == ["a1"]


# move


@pytest.mark.parametrize(
    ("place", "order"),
    [
        (("a1", ""), ["a3", "a1", "a2", "a4"]),
        (("", "a4"), ["a1", "a2", "a4", "a3"]),
        (("", ""), ["a1", "a2", "a4", "a3"]),
        (("", "a1"), ["a1", "a3", "a2", "a4"]),
    ],
)
def test_move_within_a_module(
    car: tuple[Context, Fakes], place: tuple[str, str], order: list[str]
) -> None:
    ctx, _ = car
    rec = card_moves.move(ctx, "car", "a3", "", place)
    assert _order(ctx, "a") == order
    assert rec.tutor["moved"]["module"] == "a"
    assert rec.tutor["moved"]["order"] == 3
    card_undo.card_restore({"subject": "car", "card": "a3"}, ctx)
    assert _order(ctx, "a") == ["a1", "a2", "a3", "a4"]
    assert "moved" not in ctx.subjects.cards("car")["a3"].tutor


def test_move_to_another_module_and_back(car: tuple[Context, Fakes]) -> None:
    ctx, _ = car
    card_moves.move(ctx, "car", "a4", "B", ("b2", ""))
    assert _order(ctx, "b") == ["b1", "a4", "b2"]
    assert _counts(ctx) == [3, 3]
    card_moves.move(ctx, "car", "a3", "b", ("", ""))
    assert _order(ctx, "b") == ["b1", "a4", "b2", "a3"]
    card_undo.card_restore({"subject": "car", "card": "a4"}, ctx)
    assert _order(ctx, "b") == ["b1", "b2", "a3"]
    assert _order(ctx, "a") == ["a1", "a2", "a4"]
    assert _counts(ctx) == [3, 3]


def test_move_refusals(car: tuple[Context, Fakes]) -> None:
    ctx, _ = car
    before = _snapshot(ctx)

    def why(cid: str, topic: str, place: tuple[str, str]) -> str:
        return refused(lambda: card_moves.move(ctx, "car", cid, topic, place)).message

    assert "not both" in why("a3", "", ("a1", "a2"))
    assert "next to itself" in why("a3", "", ("a3", ""))
    assert "b1 is in b, not a" in why("a3", "", ("b1", ""))
    assert "unknown card 'zz'" in why("a3", "", ("zz", ""))
    assert "unknown card 'zz'" in why("zz", "", ("", ""))
    assert _snapshot(ctx) == before
    card_moves.set_requires(ctx, "car", "a3", ["a2"])
    # a3 needs a2: a2 in the later topic b would never open first
    assert "a3 cannot require a2" in why("a2", "b", ("", ""))
    with pytest.raises(RequestError):
        card_moves.move(ctx, "car", "a3", "nowhere", ("", ""))


def test_move_into_an_empty_module(tmp_path: Path) -> None:
    from tutor.tests._cur import make_ctx

    ctx, _ = make_ctx(tmp_path)
    found = {f"a{i}": card("a", i) for i in range(1, 5)}
    mods = [module("a", status="ready", cards=4), module("c", "a", status="ready")]
    subject(ctx, modules=mods, found=found)
    card_moves.move(ctx, "car", "a4", "c", ("", ""))
    rec = ctx.subjects.cards("car")["a4"]
    assert (rec.module, rec.order, rec.tutor["moved"]["shifted"]) == ("c", 1, None)


def test_restore_after_a_move_revalidates(car: tuple[Context, Fakes]) -> None:
    ctx, _ = car
    card_moves.move(ctx, "car", "a3", "", ("a1", ""))
    found = ctx.subjects.cards("car")
    found["a1"].requires = ["a3"]  # an Editor edit since: now a3 back after a1 ...
    found["a3"].requires = ["a1"]  # ... and a cycle the restore must refuse
    ctx.subjects.commit("car", ctx.subjects.need_meta("car"), Change(cards=found))
    assert (
        "nothing"
        not in refused(
            lambda: card_undo.card_restore({"subject": "car", "card": "a3"}, ctx)
        ).message
    )
