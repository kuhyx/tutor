# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A subject's ``card_style`` (profile.json) joins every card draft prompt."""

from __future__ import annotations

from typing import TYPE_CHECKING

import pytest

from tutor.curriculum import card_style, cardgen, draft_prompt, judge, vet, wiki
from tutor.curriculum.plan_context import Scope
from tutor.curriculum.subject_store import write_json
from tutor.tests._cur import card, make_ctx, module, subject
from tutor.tests.test_cardgen import drafted

if TYPE_CHECKING:
    from pathlib import Path

STYLE = 'Fronts are formal: "Prove that ..."; math in LaTeX; a Lean 4 proof.'


def test_with_style_appends_only_a_set_style() -> None:
    assert draft_prompt.with_style("p", None) == "p"
    assert draft_prompt.with_style("p", {"card_style": "  "}) == "p"
    assert draft_prompt.with_style("p", {"card_style": 3}) == "p"
    out = draft_prompt.with_style("p", {"card_style": f" {STYLE} "})
    assert out == f"p\n\n{draft_prompt.STYLE_HEAD}:\n{STYLE}"


def test_cardgen_drafts_with_the_subjects_style(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    ctx, fakes = make_ctx(tmp_path)
    subject(ctx, modules=[module("a", status="generating")])
    write_json(ctx.subjects.dir("car") / "profile.json", {"card_style": STYLE})
    found = [wiki.Source("https://en.wikipedia.org/wiki/A", "A", "text a")]
    monkeypatch.setattr(cardgen, "sources", lambda *_: list(found))
    monkeypatch.setattr(judge, "gate", lambda _c, _s, cards, _t, _k: (cards, []))
    fakes.replies.append(drafted(6))
    cardgen.generate(ctx, "car", "a")
    assert STYLE in fakes.prompts[0][1]


def test_module_style_overrides_the_subject_for_its_module() -> None:
    profile = {
        "card_style": "plain",
        "module_style": {"math": {"card_style": "LaTeX", "code_check": "lean"}},
    }
    math = card_style.for_module(profile, "math")
    assert card_style.of(math) == "LaTeX"
    assert math["code_check"] == "lean"
    assert card_style.for_module(profile, "loops")["card_style"] == "plain"
    assert card_style.for_module(None, "math") == {}
    assert card_style.for_module({"module_style": []}, "math") == {"module_style": []}


def test_max_cards_lifts_the_cap_and_asks_for_many() -> None:
    assert card_style.limit(None, 12) == 12
    assert card_style.limit({"max_cards": 30}, 12) == 30
    assert card_style.limit({"max_cards": True}, 12) == 12
    assert card_style.limit({"max_cards": 0}, 12) == 12
    assert draft_prompt.FEW in draft_prompt.system(12)
    many = draft_prompt.system(30, many=True)
    assert draft_prompt.MANY in many
    assert draft_prompt.FEW not in many
    assert "at most 30" in many


def test_banned_words_are_named_in_the_style_and_found_in_a_text() -> None:
    profile = {
        "card_style": "plain",
        "never_name": ["Six Thinking Hats", " ", 3, "SWOT"],
    }
    assert card_style.banned(profile) == ("Six Thinking Hats", "SWOT")
    assert card_style.banned({"never_name": "SWOT"}) == ()
    assert card_style.of(profile) == (
        f"plain\n{card_style.NEVER}: Six Thinking Hats, SWOT."
    )
    words = card_style.banned(profile)
    assert card_style.named(words, "a six-thinking  hats day", "") == [words[0]]
    assert card_style.named(words, "two SWOTs") == ["SWOT"]
    assert card_style.named(words, "a swotting student") == []


def test_a_card_that_names_a_banned_word_is_sent_back(tmp_path: Path) -> None:
    ctx, _ = make_ctx(tmp_path)
    subject(ctx)
    plan = ctx.subjects.plan("car")
    assert plan is not None
    scope = Scope(ctx.subjects.need_meta("car"), plan.modules[0], plan, ())
    batch = vet.Batch(scope, [], banned=("thing",))
    found = vet._code(card("a", 1), batch, hard=False)
    assert [p.rule for p in found] == [vet.NAMES]
    assert vet._code(card("a", 1), vet.Batch(scope, []), hard=False) == []
