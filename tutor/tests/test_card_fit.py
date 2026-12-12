# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Every card fits one phone page (card-code §2): the estimate and who enforces it."""

from __future__ import annotations

import json
import logging
from pathlib import Path
from typing import TYPE_CHECKING, Any

import pytest

from tutor import card_fit, cards
from tutor.curriculum import (
    card_ops,
    card_rules,
    card_split,
    card_undo,
    draft_prompt,
    quality_judge,
    vet,
)
from tutor.curriculum.card_edit import card_edit
from tutor.curriculum.records import CardRec
from tutor.curriculum.redraft import prompts
from tutor.curriculum.source import SubjectSource
from tutor.store import Store
from tutor.tests._cur import card, module
from tutor.tests.test_card_ops import BACK, FRONT, PAGE, car_subject, refused
from tutor.tests.test_vet import _batch, item

URL_HOST = "en.wikipedia.org"

if TYPE_CHECKING:
    from tutor.curriculum.context import Context
    from tutor.tests._cur import Fakes

VECTORS = Path(__file__).resolve().parents[2] / "contract" / "card_fit.json"
THING = "https://en.wikipedia.org/wiki/Thing"
TALL_CODE = "\n".join(["y"] * 11)
LONG_BACK = " ".join([BACK] * 8)
GAS = "pushed by the expanding gas of the burning fuel"


def test_the_constants_are_the_pinned_layout() -> None:
    assert (card_fit.CONTENT_WIDTH, card_fit.CONTENT_HEIGHT) == (320, 496)
    assert card_fit.BUDGET == 421
    assert (card_fit.CODE_MAX_LINES, card_fit.CODE_MAX_CHARS) == (10, 40)


def test_every_golden_vector() -> None:
    doc = json.loads(VECTORS.read_text(encoding="utf-8"))
    assert doc["budget"] == card_fit.BUDGET
    names = [row["name"] for row in doc["cards"]]
    assert "code 10x40" in names
    assert "largest allowed (420 of 421)" in names
    for row in doc["cards"]:
        got = card_fit.measure(row["card"])
        assert (got.height, got.fits, got.error) == (
            row["height"],
            row["fits"],
            row["error"],
        ), row["name"]
        assert card_fit.problem(row["card"]) == row["error"]


def test_the_wrap_estimate() -> None:
    assert card_fit.lines("", 10) == 1
    assert card_fit.lines("a\n\nb", 10) == 3
    assert card_fit.lines("aaaa bbbb c", 9) == 2
    assert card_fit.lines("a " + "z" * 21 + " b", 10) == 5
    assert card_fit.text_height("one two", card_fit.BACK_STYLE) == 24
    assert card_fit.code_lines(" \n\t") == []
    assert card_fit.code_lines("\tx\n") == ["    x"]
    assert card_fit.code_ok("\n".join(["y" * 40] * 10))
    assert not card_fit.code_ok("y" * 41)


def test_a_measure_ignores_other_keys_and_blank_fields() -> None:
    got = card_fit.measure({"front": "Q?", "back": " ", "rev": 3, "code": None})
    assert (got.heights, got.gaps, got.height) == ({"front": 28}, 0, 28)


def test_the_detail_names_what_to_shorten() -> None:
    assert card_fit.detail({"front": "Q?", "back": "A."}) == ""
    wide = "x" * 41
    assert card_fit.detail({"front": "Q?", "code": wide}) == (
        f"code line 1 has 41 characters, at most 40: {wide!r}"
    )
    long_back = card_fit.detail({"front": "Q?", "back": " ".join(["word"] * 400)})
    assert long_back.startswith("the card is ")
    assert "at most 421 (front 28, back " in long_back


def test_the_deck_loader_refuses_a_too_tall_card(tmp_path: Path) -> None:
    topic = cards.Topic("t", "T", ("t-",))
    raw = {
        "id": "t-x",
        "front": "What is x?",
        "back": "It is x.",
        "source": THING,
        "excerpt": "a thing is an object that one need not name",
        "code": TALL_CODE,
    }
    (tmp_path / "t.json").write_text(json.dumps([raw]), encoding="utf-8")
    with pytest.raises(cards.CardError, match=r"\(t-x\): too tall for a phone: code"):
        cards.load_topic(tmp_path / "t.json", topic)
    assert cards.validate_card(raw, topic, "t", fit=False).code == TALL_CODE
    ok = cards.validate_card({**raw, "code": "y"}, topic, "t")
    assert cards.fit_problem(ok) is None


def test_a_card_record_measures_itself() -> None:
    rec = card("a", 1)
    assert rec.fits()
    assert rec.too_tall() is None
    assert rec.measure().heights["source"] == card_fit.SOURCE_LINE
    rec.code = TALL_CODE
    assert not rec.fits()
    assert rec.too_tall() == "too tall for a phone: code"
    assert rec.to_json()["code"] == TALL_CODE  # stored cards stay writable


def test_check_set_checks_only_the_changed_cards() -> None:
    mods = {"a": module("a")}
    found = {"a1": card("a", 1), "a2": card("a", 2, code=TALL_CODE)}
    card_rules.check_set(found, mods, ["a1"])  # a2 untouched: not re-judged
    with pytest.raises(cards.CardError, match="too tall for a phone: code"):
        card_rules.check_set(found, mods, ["a2"])
    with pytest.raises(cards.CardError, match="too tall"):
        card_rules.check_set(found, mods)  # None: every live card
    found["a2"].suspended = True
    card_rules.check_set(found, mods)
    stored = card_rules.as_card("a2", found["a2"], mods["a"], fit=False)
    assert stored.code == TALL_CODE


def test_a_stored_too_tall_card_is_still_served(car: tuple[Context, Fakes]) -> None:
    ctx, _ = car
    _store_tall(ctx, "a1")
    served = SubjectSource(Store(ctx.data_dir), ctx, "car").cards()
    assert any(c.id == "a1" and c.code == TALL_CODE for c in served)


def _store_tall(ctx: Context, cid: str) -> None:
    from tutor.curriculum.subject_store import Change

    found = ctx.subjects.cards("car")
    found[cid].code = TALL_CODE
    ctx.subjects.commit("car", ctx.subjects.need_meta("car"), Change(cards=found))


@pytest.fixture
def car(tmp_path: Path) -> tuple[Context, Fakes]:
    ctx, fakes = car_subject(tmp_path)
    fakes.texts[THING] = PAGE
    return ctx, fakes


def _edit(ctx: Context, **over: Any) -> dict[str, Any]:
    old = ctx.subjects.cards("car")["a1"]
    body = {
        "subject": "car",
        "card": "a1",
        "module": "a",
        "front": old.front,
        "back": old.back,
        "source": old.source,
        "excerpt": old.excerpt,
        "requires": [],
    }
    return {**body, **over}


def test_an_edit_too_tall_is_refused_and_changes_nothing(
    car: tuple[Context, Fakes],
) -> None:
    ctx, fakes = car
    before = ctx.subjects.cards("car")["a1"]
    for body, field in (
        (_edit(ctx, code=TALL_CODE), "code"),
        (_edit(ctx, code="y" * 41), "code"),
        (_edit(ctx, back=" ".join(["abcdefghijklmno"] * 30)), "back"),
        (
            _edit(ctx, mnemonic=" ".join(["mnemonic"] * 40), front="abcdefghij " * 20),
            "front",
        ),
    ):
        err = refused(lambda body=body: card_edit(body, ctx))
        assert err.message == f"too tall for a phone: {field}"
    assert ctx.subjects.cards("car")["a1"] == before
    assert fakes.prompts == []  # refused before the judge


def test_an_edit_keeps_a_stored_too_tall_code_and_is_refused(
    car: tuple[Context, Fakes],
) -> None:
    ctx, _ = car
    _store_tall(ctx, "a1")
    err = refused(lambda: card_edit(_edit(ctx, front="What is thing one?"), ctx))
    assert err.message == "too tall for a phone: code"
    card_edit(_edit(ctx, front="What is thing one?", code="y"), ctx)
    assert ctx.subjects.cards("car")["a1"].code == "y"
    new = _edit(ctx, card=None, front="What is a new thing?", code=TALL_CODE)
    assert refused(lambda: card_edit(new, ctx)).message.endswith(": code")


def test_a_restore_of_a_too_tall_card_is_refused(car: tuple[Context, Fakes]) -> None:
    ctx, _ = car
    _store_tall(ctx, "a1")
    card_ops.remove(ctx, "car", "a1")
    err = refused(lambda: card_undo.restore(ctx, "car", "a1"))
    assert "too tall for a phone: code" in err.message
    assert ctx.subjects.cards("car")["a1"].suspended


def test_vet_redrafts_a_too_tall_card_twice_then_drops_it(
    tmp_path: Path, caplog: pytest.LogCaptureFixture
) -> None:
    ctx, fakes, batch = _batch(tmp_path)
    tall = item("x", code=TALL_CODE)
    again = {"cards": [{**tall, "fixes": "x"}]}
    fakes.replies = [again, again]
    with caplog.at_level(logging.WARNING):
        out = vet.vet(ctx, batch, [tall])
    assert out.kept == {}
    assert out.rounds == vet.TALL_REDRAFTS
    assert out.tall == {"x": 3}
    assert out.dropped == [
        "x: a/x (x): too tall for a phone: code (code has 11 lines, at most 10)"
    ]
    assert fakes.replies == []
    assert "too tall for a phone: code" in fakes.prompts[0][1]
    assert "after 2 redrafts" in caplog.text


def test_vet_keeps_a_card_its_redraft_made_fit(tmp_path: Path) -> None:
    ctx, fakes, batch = _batch(tmp_path)
    tall = item("x", code=TALL_CODE)
    fixed = {**item("x", code="y"), "fixes": "x"}
    fakes.replies = [{"cards": [fixed]}, {"verdicts": [{"id": "x", "broken": []}]}]
    out = vet.vet(ctx, batch, [tall])
    assert list(out.kept) == ["x"]
    assert (out.rounds, out.tall) == (1, {"x": 1})


def test_the_prompts_carry_the_ten_by_forty_rule() -> None:
    for text in (draft_prompt.FIELDS, quality_judge.REPAIR_SYSTEM):
        assert card_fit.CODE_RULE in text
        assert card_fit.PAGE_RULE in text
        assert "20 lines" not in text
    assert "mirror image" in card_fit.CODE_RULE  # named as what NOT to write
    assert "cut to the `code` rule" in prompts.draft_system(12)
    assert card_fit.PAGE_RULE in card_split.REFIT_SYSTEM


def test_a_split_child_too_tall_is_redrafted_until_it_fits(
    car: tuple[Context, Fakes],
) -> None:
    ctx, fakes = car
    tall = card_split.Part(FRONT, LONG_BACK, "", "slides up and down inside")
    fine = card_split.Part("What pushes a piston?", "The expanding gas.", "", GAS)
    fakes.replies = [{"front": FRONT, "back": BACK, "quote": ""}]
    _, ids = card_split.split(ctx, "car", "a1", [tall, fine])
    found = ctx.subjects.cards("car")
    assert [found[i].back for i in ids] == [BACK, "The expanding gas."]
    assert all(found[i].fits() for i in ids)
    system, prompt = fakes.prompts[0]
    assert system == card_split.REFIT_SYSTEM
    assert "too tall for a phone: back" in prompt


def test_a_split_child_still_too_tall_is_dropped(
    car: tuple[Context, Fakes], caplog: pytest.LogCaptureFixture
) -> None:
    ctx, fakes = car
    tall = card_split.Part(FRONT, LONG_BACK, "", "slides up and down inside")
    fine = card_split.Part("What pushes a piston?", "The expanding gas.", "", GAS)
    other = card_split.Part(
        "What moves in the cylinder?", "The piston.", "", "slides up and down"
    )
    again = {"front": FRONT, "back": LONG_BACK, "quote": "slides up and down"}
    fakes.replies = [{"front": "", "back": "", "quote": ""}, again]
    with caplog.at_level(logging.WARNING):
        _, ids = card_split.split(ctx, "car", "a1", [tall, fine, other])
    assert len(ids) == 2
    assert fakes.replies == []
    assert "was refused" in caplog.text
    assert "dropped: still too tall for a phone: back after 2 redrafts" in caplog.text


def test_a_split_left_with_too_few_children_is_refused(
    car: tuple[Context, Fakes],
) -> None:
    ctx, fakes = car
    before = ctx.subjects.cards("car")
    tall = card_split.Part(FRONT, LONG_BACK, "", "slides up and down inside")
    fine = card_split.Part("What pushes a piston?", "The expanding gas.", "", GAS)
    again = {"front": FRONT, "back": LONG_BACK, "quote": "slides up and down"}
    fakes.replies = [again, again]
    err = refused(lambda: card_split.split(ctx, "car", "a1", [tall, fine]))
    assert err.message == "a split needs 2-4 cards that fit; too tall for a phone: back"
    assert ctx.subjects.cards("car") == before


def test_a_split_part_carries_code_and_mnemonic(car: tuple[Context, Fakes]) -> None:
    ctx, _ = car
    parts = [
        card_split.Part(FRONT, BACK, "", "", "let x = 1;\n", " a  b "),
        card_split.Part("What pushes a piston?", "The expanding gas.", "", GAS),
    ]
    _, ids = card_split.split(ctx, "car", "a1", parts)
    child = ctx.subjects.cards("car")[ids[0]]
    assert (child.code, child.mnemonic) == ("let x = 1;", "a b")
    assert isinstance(child, CardRec)


class _Lengths:
    """Word lengths of 2-10 characters, spread like prose (a fixed LCG)."""

    def __init__(self, seed: int) -> None:
        self.state = seed

    def next(self) -> int:
        self.state = (self.state * 1103515245 + 12345) % 2**31
        return 2 + (self.state >> 16) % 9


def _prose(rng: _Lengths, most: int) -> str:
    """Words of 2-10 characters, as many as ``most`` characters hold."""
    out = ""
    while True:
        word = "x" * rng.next()
        if len(out) + len(word) + bool(out) > most:
            return out
        out += (" " if out else "") + word


@pytest.mark.parametrize(
    ("back", "code"),
    [
        (card_fit.SIZE_BACK, card_fit.SIZE_CODE),
        (card_fit.SIZE_BACK_ALONE, 0),
        (card_fit.SIZE_BACK_LONG_CODE, card_fit.CODE_MAX_LINES),
    ],
)
def test_a_card_at_the_sizes_the_drafter_is_told_fits(back: int, code: int) -> None:
    rng = _Lengths(7)
    tries = 500
    fit = sum(
        card_fit.measure(
            {
                "front": _prose(rng, card_fit.SIZE_FRONT),
                "back": _prose(rng, back),
                "code": "\n".join(["y" * card_fit.CODE_MAX_CHARS] * code),
                "mnemonic": _prose(rng, card_fit.SIZE_MNEMONIC),
                "excerpt": _prose(rng, card_fit.SIZE_EXCERPT),
                "source": URL_HOST,
            }
        ).fits
        for _ in range(tries)
    )
    assert fit >= tries * 0.99


def test_the_drafter_and_the_fixer_read_the_sizes() -> None:
    said = f"front {card_fit.SIZE_FRONT}, back {card_fit.SIZE_BACK}"
    assert said in card_fit.PAGE_RULE
    assert said in draft_prompt.system(12)
    assert said in quality_judge.REPAIR_SYSTEM
