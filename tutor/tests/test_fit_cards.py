# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``python -m tutor fit-cards``: backup, dry run, in-place rewrite, split, re-run."""

from __future__ import annotations

import fcntl
from typing import TYPE_CHECKING, Any

import pytest

from tutor import __main__ as tutor_main
from tutor.curriculum import fit_cards, quality_judge
from tutor.curriculum.errors import CLAUDE_UNAVAILABLE, MODEL_ERROR, RequestError
from tutor.curriculum.records import Meta
from tutor.curriculum.subject_store import Change
from tutor.tests._cur import T0, card, make_ctx, module, review, subject, taught

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.curriculum.context import Context
    from tutor.tests._cur import Fakes

URL = "https://example.org/piston"
PAGE = (
    "A piston is a component of reciprocating engines. It slides up and down "
    "inside the cylinder, pushed by the expanding gas of the burning fuel."
)
ONE = "A piston is a component of reciprocating engines."
TWO = "It slides up and down inside the cylinder, pushed by the expanding gas"
TALL = "\n".join(["y"] * 11)


def _nowait(_ctx: Context) -> None:
    """Tests have no live chat to wait for."""


def _car(tmp_path: Path) -> tuple[Context, Fakes]:
    ctx, fakes = make_ctx(tmp_path)
    fakes.auto_judge = False
    fakes.texts[URL] = PAGE
    found = {
        f"a{i}": card(
            "a", i, source=URL, excerpt=ONE, **({"code": TALL} if i == 1 else {})
        )
        for i in range(1, 4)
    }
    subject(
        ctx,
        modules=[module("a", status="ready", cards=3), module("b", "a")],
        found=found,
    )
    return ctx, fakes


def _fix(cid: str, fixes: str, **over: Any) -> dict[str, Any]:
    base = {
        "id": cid,
        "fixes": fixes,
        "front": "What is a piston?",
        "back": "A part of a reciprocating engine.",
        "mnemonic": "",
        "code": "let p = 1;",
        "source": 1,
        "excerpt": ONE,
        "requires": [],
    }
    return {**base, **over}


def _ok(*ids: str) -> dict[str, Any]:
    return {"verdicts": [{"id": i, "broken": [], "why": ""} for i in ids]}


def test_dry_run_reports_counts_and_ids_and_writes_nothing(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    ctx, _ = _car(tmp_path)
    before = (ctx.subjects.dir("car") / "cards.json").read_text()
    code = fit_cards.main(["--dry-run", "--data", str(tmp_path)], lambda _p: ctx)
    out = capsys.readouterr().out.splitlines()
    assert code == 0
    assert out == ["car: 1 too tall: a1", "dry run, nothing written: 1 too tall"]
    assert (ctx.subjects.dir("car") / "cards.json").read_text() == before
    assert not (tmp_path / "backups").exists()
    assert tutor_main.TOOLS["fit-cards"] is fit_cards


def test_a_card_is_rewritten_in_place_keeping_its_schedule(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    ctx, fakes = _car(tmp_path)
    ctx.subjects.commit("bare", Meta("Bare", "learn", "active", T0))  # no cards.json
    taught(ctx, "car", "a1", T0)
    review(ctx, "car", "a1", T0 + 10**8, 3)
    before = ctx.fold().card("car", "a1")
    raw = (ctx.subjects.dir("car") / "cards.json").read_text()
    fakes.replies = [{"cards": [_fix("a1", "a1")]}, _ok("a1")]
    code = fit_cards.main([], lambda _p: ctx, _nowait)
    out = capsys.readouterr().out.splitlines()
    assert code == 0
    assert out[1:] == [
        "bare: 0 too tall, 0 rewritten, 0 split, 0 left",
        "car: 1 too tall, 1 rewritten, 0 split, 0 left",
        "0 too tall left",
    ]
    rec = ctx.subjects.cards("car")["a1"]
    assert (rec.rev, rec.code, rec.front, rec.order) == (
        2,
        "let p = 1;",
        "What is a piston?",
        1,
    )
    assert not rec.suspended
    assert rec.fits()
    after = ctx.fold().card("car", "a1")
    assert (after.reviews, after.taught) == (before.reviews, before.taught)
    assert "too tall for a phone: code" in fakes.prompts[0][1]
    saved = list((tmp_path / "backups").glob("fit-cards-*/car/cards.json"))
    assert [p.read_text() for p in saved] == [raw]
    assert fit_cards.too_tall(ctx, "car") == {}
    capsys.readouterr()
    assert fit_cards.main(["--subject", "car"], lambda _p: ctx, _nowait) == 0
    out = capsys.readouterr().out.splitlines()
    assert out[1:] == [
        "car: 0 too tall, 0 rewritten, 0 split, 0 left",
        "0 too tall left",
    ]
    assert len(list((tmp_path / "backups").iterdir())) == 2  # same second: -2


def test_an_idea_too_big_for_one_card_is_split(tmp_path: Path) -> None:
    ctx, fakes = _car(tmp_path)
    two = [
        _fix("a1", "a1", code="let s = 0;"),
        _fix(
            "a1-loop",
            "a1",
            front="What moves a piston?",
            back="Expanding gas.",
            code="for (;;) {}",
            excerpt=TWO,
        ),
    ]
    fakes.replies = [{"cards": two}, _ok("a1"), _ok("a1-loop")]
    report = fit_cards.fit_subject(ctx, "car", _nowait)
    outcome = report.done["a1"]
    assert outcome.startswith("split: ")
    found = ctx.subjects.cards("car")
    assert found["a1"].suspended
    kids = outcome.removeprefix("split: ").split(", ")
    assert [found[k].split_of for k in kids] == ["a1", "a1"]
    assert [found[k].code for k in kids] == ["let s = 0;", "for (;;) {}"]
    assert report.line() == "car: 1 too tall, 0 rewritten, 1 split, 0 left"


def test_a_card_that_will_not_fit_is_left_and_listed(tmp_path: Path) -> None:
    ctx, fakes = _car(tmp_path)
    again = {"cards": [_fix("a1", "a1", code=TALL)]}
    fakes.replies = [again, again, {"cards": []}]
    report = fit_cards.fit_subject(ctx, "car", _nowait)
    assert report.done == {"a1": "unfit: too tall for a phone: code"}
    assert fit_cards.TWO_CARDS in fakes.prompts[-1][1]
    assert report.line() == "car: 1 too tall, 0 rewritten, 0 split, 1 left: a1"
    assert ctx.subjects.cards("car")["a1"].rev == 1
    fakes.replies = [again, again, {"cards": []}]
    assert fit_cards.main([], lambda _p: ctx, _nowait) == 1  # one left: exit 1


def test_skips_and_refusals(tmp_path: Path) -> None:
    ctx, fakes = _car(tmp_path)
    found = ctx.subjects.cards("car")
    found["z1"] = card("zz", 1, code=TALL)  # its module is not in the plan
    found["a2"].code, found["a2"].source = TALL, "https://example.org/gone"
    ctx.subjects.commit("car", ctx.subjects.need_meta("car"), Change(cards=found))
    fakes.replies = [RequestError(MODEL_ERROR, "bad answer")]
    report = fit_cards.fit_subject(ctx, "car", _nowait)
    assert report.done == {
        "a1": "error: bad answer",
        "a2": "skipped: cannot read https://example.org/gone",
        "z1": "skipped: no module zz",
    }
    fakes.replies = [RequestError(CLAUDE_UNAVAILABLE, "down")]
    with pytest.raises(RequestError):
        fit_cards.fit_subject(ctx, "car", _nowait)
    fakes.replies = [RequestError(CLAUDE_UNAVAILABLE, "down")]
    assert fit_cards.main(["--subject", "car"], lambda _p: ctx, _nowait) == 2
    assert fit_cards.main(["--subject", "nope"], lambda _p: ctx, _nowait) == 2


def test_a_card_changed_meanwhile_is_not_overwritten(tmp_path: Path) -> None:
    ctx, fakes = _car(tmp_path)
    fakes.replies = [{"cards": [_fix("a1", "a1")]}, _ok("a1")]
    calls: list[int] = []

    def wait(_ctx: Context) -> None:
        calls.append(1)
        if len(calls) == 3:  # after both model calls: the server edits a1
            found = ctx.subjects.cards("car")
            found["a1"].rev = 5
            ctx.subjects.commit(
                "car", ctx.subjects.need_meta("car"), Change(cards=found)
            )

    out = fit_cards.fit_one(ctx, "car", "a1", wait)
    assert out == "changed: the card changed meanwhile, run again"
    assert ctx.subjects.cards("car")["a1"].code == TALL


def test_a_write_the_deck_rules_refuse_and_a_refused_split(tmp_path: Path) -> None:
    ctx, fakes = _car(tmp_path)
    found = ctx.subjects.cards("car")
    found["a3"].requires = ["ghost"]  # a broken deck: check_set refuses any write
    ctx.subjects.commit("car", ctx.subjects.need_meta("car"), Change(cards=found))
    fakes.replies = [{"cards": [_fix("a1", "a1")]}, _ok("a1")]
    out = fit_cards.fit_one(ctx, "car", "a1", _nowait)
    assert out.startswith("refused: ")
    assert "ghost" in out
    two = [
        _fix("a1", "a1"),
        _fix("a1-b", "a1", front="What moves a piston?", excerpt=TWO),
    ]
    fakes.replies = [{"cards": two}, _ok("a1"), _ok("a1-b")]
    out = fit_cards.fit_one(ctx, "car", "a1", _nowait)
    assert out.startswith("refused: ")
    assert "ghost" in out


def test_one_run_per_data_dir(tmp_path: Path) -> None:
    ctx, _ = _car(tmp_path)
    with (tmp_path / fit_cards.LOCK_FILE).open("w") as held:
        fcntl.flock(held, fcntl.LOCK_EX)
        assert fit_cards.main([], lambda _p: ctx, _nowait) == 2


def test_idle_waits_while_a_reply_is_in_flight(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    ctx, _ = make_ctx(tmp_path)
    answers = [True, True, False]
    slept: list[float] = []
    monkeypatch.setattr(fit_cards, "reply_in_flight", lambda _d, _t: answers.pop(0))
    monkeypatch.setattr("tutor.curriculum.fit_cards.time.sleep", slept.append)
    fit_cards.idle(ctx)
    assert slept == [fit_cards.POLL_S] * 2


def test_the_draft_tier_waits_before_each_call(tmp_path: Path) -> None:
    ctx, fakes = make_ctx(tmp_path)
    fakes.auto_judge = False
    fakes.replies = [{"cards": []}]
    seen: list[int] = []
    drafting = fit_cards._waiting(ctx, lambda _c: seen.append(1))
    assert drafting.model(quality_judge.REPAIR_SYSTEM, "p", {}) == {"cards": []}
    assert seen == [1]
    assert fakes.prompts == [(quality_judge.REPAIR_SYSTEM, "p")]
