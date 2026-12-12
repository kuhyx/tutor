# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A subject's ``card_style`` (profile.json) joins every card draft prompt."""

from __future__ import annotations

from typing import TYPE_CHECKING

import pytest

from tutor.curriculum import card_style, cardgen, draft_prompt, judge, wiki
from tutor.curriculum.subject_store import write_json
from tutor.tests._cur import make_ctx, module, subject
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
