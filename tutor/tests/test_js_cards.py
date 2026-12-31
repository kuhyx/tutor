# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The JavaScript method cards: the pack, its own subject, nothing taught."""

from __future__ import annotations

import json
from typing import TYPE_CHECKING

from tutor.__main__ import main as tutor_main
from tutor.curriculum import card_rules, js_cards
from tutor.curriculum.records import Module
from tutor.curriculum.subject_store import Change
from tutor.sources import Mismatch
from tutor.tests._cur import make_ctx

if TYPE_CHECKING:
    from pathlib import Path

    import pytest

SUBJ = js_cards.SUBJECT


def test_every_card_keeps_the_card_rules_and_names_a_module() -> None:
    cards = js_cards.pack()
    assert len(cards) == 98
    assert {c.module for c in cards.values()} == set(js_cards.MODULES)
    modules = {mid: Module(mid, *text) for mid, text in js_cards.MODULES.items()}
    card_rules.check_set(cards, modules)
    assert all(
        c.source.startswith("https://developer.mozilla.org/") for c in cards.values()
    )


def test_seed_makes_its_own_subject_and_teaches_nothing(tmp_path: Path) -> None:
    ctx, _ = make_ctx(tmp_path)
    got = js_cards.seed(ctx)
    assert len(got.added) == 98
    assert (got.taught, got.skipped) == ([], {})
    plan = ctx.subjects.plan(SUBJ)
    assert plan is not None
    assert [m.id for m in plan.modules] == list(js_cards.MODULES)
    assert {m.status for m in plan.modules} == {"ready"}
    assert sum(m.cards for m in plan.modules) == 98
    assert ctx.subjects.need_meta(SUBJ).title == "JavaScript methods"
    assert ctx.fold().taught_ids(SUBJ) == set()


def test_a_second_seed_changes_nothing_he_edited(tmp_path: Path) -> None:
    ctx, _ = make_ctx(tmp_path)
    js_cards.seed(ctx)
    cards = ctx.subjects.cards(SUBJ)
    cards["js-array-push"].back = "his own words"
    del cards["js-array-pop"]
    ctx.subjects.commit(SUBJ, ctx.subjects.need_meta(SUBJ), Change(cards=cards))
    assert js_cards.seed(ctx).added == ["js-array-pop"]
    assert js_cards.seed(ctx).added == []
    assert ctx.subjects.cards(SUBJ)["js-array-push"].back == "his own words"


def test_the_cli_exits_1_when_a_source_no_longer_has_the_sentence(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    ctx, _ = make_ctx(tmp_path)
    real = ctx.check

    def check(cid: str, source: str, excerpt: str) -> Mismatch | None:
        if cid == "js-array-push":
            return Mismatch(cid, source, "not on the page")
        return real(cid, source, excerpt)

    ctx.check = check
    monkeypatch.setattr(js_cards, "Context", lambda _root: ctx)
    assert tutor_main(["js-cards", "--data", str(tmp_path)]) == 1
    out = json.loads(capsys.readouterr().out)
    assert out["skipped"] == {"js-array-push": "excerpt check failed: not on the page"}
    assert len(out["added"]) == 97
