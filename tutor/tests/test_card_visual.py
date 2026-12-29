# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A card's drawing: its check, the tutor's ``visual`` edit, the card's budget."""

from __future__ import annotations

import asyncio
from typing import TYPE_CHECKING, Any

import pytest

from tutor import card_visual, cards, edit_flow, prompt
from tutor.card_requests import CardEdit
from tutor.curriculum import card_edit, card_ops, card_rules
from tutor.curriculum.errors import RequestError
from tutor.curriculum.records import CardRec
from tutor.relay import protocol
from tutor.tests._fakes import FakeSession, turn
from tutor.tests.test_card_ops import car_subject
from tutor.tests.test_engine_card_edits import _car, _engine

if TYPE_CHECKING:
    from pathlib import Path

FIGURE: dict[str, Any] = {
    "title": "A line",
    "x": [0, 4],
    "y": [0, 4],
    "items": [{"kind": "line", "at": [[0, 0], [4, 4]]}],
}
SHADER = {"title": "Red", "source": "void main() {}"}
VISUAL = {"side": "back", "figure": FIGURE}


def test_a_drawing_is_one_figure_or_one_shader() -> None:
    assert card_visual.check(None) == ({}, [])
    assert card_visual.check(VISUAL) == (VISUAL, [])
    coded = {"side": "front", "shader": SHADER}
    assert card_visual.check({**coded, "figure": None}) == (coded, [])
    one = ["a drawing needs one usable `figure` or `shader`"]
    assert card_visual.check({**VISUAL, "shader": SHADER}) == ({}, one)
    assert card_visual.check({"side": "back"}) == ({}, one)


@pytest.mark.parametrize("raw", ["back", {"side": "left", "figure": FIGURE}])
def test_a_drawing_has_a_side(raw: object) -> None:
    assert card_visual.check(raw) == ({}, ["`side` must be front or back"])


def test_a_drawing_with_a_bad_item_or_too_many_bytes_is_refused() -> None:
    bad = {**FIGURE, "items": [*FIGURE["items"], {"kind": "blob"}]}
    found, wrong = card_visual.check({"side": "back", "figure": bad})
    assert found == {}
    assert wrong == ["item 2 left out: unknown kind 'blob'"]
    long = {**SHADER, "source": "void main() {}" + "/" * card_visual.MAX_BYTES}
    found, wrong = card_visual.check({"side": "back", "shader": long})
    assert found == {}
    assert "at most 3000" in wrong[0]


def test_the_drawing_has_a_budget_beside_the_cards(tmp_path: Path) -> None:
    ctx, _ = car_subject(tmp_path)
    rec = ctx.subjects.cards("car")["a1"]
    assert "visual" not in rec.to_json()
    rec.visual = {"side": "back", "shader": {**SHADER, "source": "x" * 2_500}}
    assert CardRec.from_json(rec.to_json()) == rec


def test_the_tutor_reads_the_cards_drawing(tmp_path: Path) -> None:
    ctx, _ = car_subject(tmp_path)
    rec = ctx.subjects.cards("car")["a1"]
    module = ctx.subjects.plan("car").module(rec.module)
    assert module is not None
    assert "drawing (" not in prompt.system_prompt(
        card_rules.as_card("a1", rec, module), []
    )
    rec.visual = VISUAL
    text = prompt.system_prompt(card_rules.as_card("a1", rec, module), [])
    assert "drawing (the learner sees it with the card's back): {" in text
    raw = {**card_rules.raw("a1", rec), "visual": "a line"}
    with pytest.raises(cards.CardError, match="visual must be an object"):
        cards.validate_card(raw, card_rules.topic(module), "m/a1")


def test_the_turns_drawing_goes_on_the_card_and_off_again(tmp_path: Path) -> None:
    _car(tmp_path)
    fake = FakeSession(
        turn("What do you remember of thing 0?"),
        turn("Look.", figure=FIGURE, card_edits=(CardEdit("visual"),)),
        turn("Off it goes.", card_edits=(CardEdit("visual", text="none"),)),
        turn("Nothing drawn.", card_edits=(CardEdit("visual", text="front"),)),
    )
    engine = _engine(tmp_path, fake)
    asyncio.run(engine.start(subject="car"))
    before = engine.ctx.subjects.cards("car")["c0"].rev
    asyncio.run(engine.reply("draw it please"))
    card = engine.ctx.subjects.cards("car")["c0"]
    assert (card.visual, card.rev) == (VISUAL, before)
    assert engine.messages[-1]["notice_kinds"] == ["visual_set"]
    asyncio.run(engine.reply("take it off"))
    assert engine.ctx.subjects.cards("car")["c0"].visual == {}
    assert engine.messages[-1]["notices"] == ["Drawing cleared: What is thing 0 of a?"]
    asyncio.run(engine.reply("and now?"))
    assert "notices" not in engine.messages[-1]


def test_a_drawing_for_no_card_is_refused(tmp_path: Path) -> None:
    ctx, _ = car_subject(tmp_path)
    edit = CardEdit("visual", card="zz", drawing=VISUAL)
    done = edit_flow.apply_edits(ctx, "car", "a1", (edit,))
    assert done.refusals == ["visual zz: unknown card 'zz' in car"]
    with pytest.raises(RequestError, match="the drawing of a1 was refused"):
        card_ops.draw(ctx, "car", {"a1": {"side": "back"}})


def test_an_edit_keeps_sets_and_clears_the_drawing(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(card_rules, "source_problem", lambda *_a: None)
    ctx, _ = car_subject(tmp_path)
    card_ops.draw(ctx, "car", {"a1": VISUAL})
    rec = ctx.subjects.cards("car")["a1"]
    body = {
        "subject": "car",
        "card": "a1",
        "module": rec.module,
        **{k: getattr(rec, k) for k in card_edit.FIELDS},
    }

    def saved(**more: object) -> dict[str, Any]:
        card_edit.card_edit({**body, **more}, ctx, judged=False)
        return ctx.subjects.cards("car")["a1"].visual

    assert saved() == VISUAL
    assert saved(visual=None) == VISUAL
    assert saved(visual={**VISUAL, "side": "front"})["side"] == "front"
    with pytest.raises(RequestError, match="the drawing was refused: `side`"):
        saved(visual={"side": "top"})
    assert saved(visual="") == {}


def test_the_relay_takes_a_drawing_an_empty_one_or_none() -> None:
    check = protocol.KINDS["card_edit"][1]["visual"]
    assert [check(v) for v in (None, "", VISUAL)] == [None, "", VISUAL]
    with pytest.raises(ValueError, match=r"^$"):
        check("a line")
