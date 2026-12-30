# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``reshape-subject``: other modules, the same cards and history."""

from __future__ import annotations

import json
from typing import TYPE_CHECKING, Any

import pytest

from tutor.__main__ import TOOLS
from tutor.curriculum import paths, reshape, reshape_cli
from tutor.curriculum.errors import RequestError
from tutor.curriculum.subject_store import Change, read_json, write_json
from tutor.curriculum.webpages import module_pins
from tutor.tests._cur import T0, card, make_ctx, module, subject, taught

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.curriculum.context import Context

PAGE = "https://example.com/hats"


def _row(mid: str, *requires: str, **kw: Any) -> dict[str, Any]:
    return {"id": mid, "title": mid.title(), "requires": list(requires), **kw}


SHAPE: dict[str, Any] = {
    "profile": {"max_cards": 30},
    "modules": [
        _row("ideas", style={"never_name": ["Hats"]}),
        _row("a", "ideas", cards=["b1"], pins=[PAGE]),
        _row("hats", "a", cards=["a2"]),
    ],
}


def _car(root: Path) -> Context:
    ctx, _ = make_ctx(root)
    found = {
        "a1": card("a", 1),
        "a2": card("a", 2, "a1"),
        "b1": card("b", 1),
        "b2": card("b", 2, suspended=True),
    }
    subject(ctx, modules=[module("a", status="ready"), module("b", "a")], found=found)
    taught(ctx, "car", "a1", T0)
    return ctx


def _shape(root: Path, shape: object = None) -> list[str]:
    rows = shape
    if rows is None:
        rows = json.loads(json.dumps(SHAPE))
        rows["modules"][1]["cards"].append("b2")
    (root / "plan.json").write_text(json.dumps(rows), encoding="utf-8")
    return ["car", "--plan", str(root / "plan.json"), "--data", str(root)]


def _main(ctx: Context, argv: list[str], copy: Context | None = None) -> int:
    def make(root: Path) -> Context:
        return copy if copy and root == copy.data_dir else ctx

    return reshape_cli.main(argv, make)


def test_cards_move_by_id_and_the_old_files_are_kept(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    assert TOOLS["reshape-subject"] is reshape_cli
    ctx = _car(tmp_path)
    rev = ctx.subjects.need_meta("car").rev
    assert _main(ctx, [*_shape(tmp_path), "--dry-run"]) == 0
    assert "dry run" in capsys.readouterr().out
    assert ctx.subjects.need_meta("car").rev == rev
    assert _main(ctx, _shape(tmp_path)) == 0
    assert "3 modules; 3 of 4 cards move, 0 new" in capsys.readouterr().out
    plan, cards = ctx.subjects.plan("car"), ctx.subjects.cards("car")
    assert plan is not None
    assert plan.rev == 2
    assert [(m.id, m.status, m.cards, m.pregenerated) for m in plan.modules] == [
        ("ideas", "generating", 0, False),  # requires nothing: open, drafted next
        ("a", "generating", 2, True),
        ("hats", "generating", 1, True),
    ]
    where = [(c, r.module, r.order) for c, r in cards.items()]
    assert where == [("a1", "a", 1), ("b1", "a", 2), ("b2", "a", 3), ("a2", "hats", 1)]
    profile = ctx.subjects.profile_raw("car")
    assert profile == {
        "max_cards": 30,
        "module_style": {"ideas": {"never_name": ["Hats"]}},
    }
    assert module_pins(ctx.subjects.dir("car"), "a") == (PAGE,)
    assert ctx.subjects.need_meta("car").rev == rev + 1
    backup = next((tmp_path / "backups").glob("reshape-*-car"))
    old = json.loads((backup / "car" / "plan.json").read_text("utf-8"))
    assert [m["id"] for m in old["modules"]] == ["a", "b"]
    assert (backup / "UNDO.txt").is_file()


def test_a_drafted_copys_cards_come_along(tmp_path: Path) -> None:
    live, copy = _car(tmp_path / "live"), _car(tmp_path / "copy")
    argv = _shape(tmp_path / "live")
    assert _main(copy, [*argv[:3], "--data", str(copy.data_dir)]) == 0
    plan, cards = copy.subjects.plan("car"), copy.subjects.cards("car")
    assert plan is not None
    for mid, status in (("ideas", "ready"), ("a", "ready"), ("hats", "failed")):
        plan.modules[["ideas", "a", "hats"].index(mid)].status = status
    cards |= {"i1": card("ideas", 1), "a9": card("a", 9), "h9": card("hats", 9)}
    meta = copy.subjects.need_meta("car")
    copy.subjects.commit("car", meta, Change(plan=plan, cards=cards))
    write_json(copy.subjects.dir("car") / paths.FILE, {"i1": {"rev": 1, "path": {}}})
    assert _main(live, [*argv, "--cards-from", str(copy.data_dir)], copy) == 0
    plan = live.subjects.plan("car")
    assert plan is not None
    # "a" holds a taught card, so it is open at once; "hats" drafts live.
    assert [m.status for m in plan.modules] == ["ready", "ready", "generating"]
    assert live.subjects.cards("car")["i1"].module == "ideas"
    assert read_json(live.subjects.dir("car") / paths.FILE, {}) == {
        "i1": {"rev": 1, "path": {}}
    }
    write_json(live.subjects.dir("car") / paths.FILE, [])  # not a table: left alone
    reshape_cli._paths(live, copy, "car", ["i1"])
    assert read_json(live.subjects.dir("car") / paths.FILE, {}) == []


BAD: list[tuple[object, str]] = [
    ([], "not a JSON object"),
    ({}, "needs a modules list"),
    ({"modules": [_row("a"), _row("a")]}, "twice"),
    ({"modules": [_row("a", "b"), _row("b")]}, "not an earlier module"),
    ({"modules": [_row("a", cards=["zz"])]}, "not a card of the subject"),
    ({"modules": [_row("a", cards=["b1"]), _row("b", cards=["b1"])]}, "listed twice"),
    ({"modules": [_row("a")]}, "moved nowhere: b1, b2"),
    ({"modules": [_row("a"), _row("b", prefixes=["x-"])]}, "breaks a card rule"),
]


@pytest.mark.parametrize(("shape", "why"), BAD)
def test_a_wrong_shape_is_refused(
    tmp_path: Path, capsys: pytest.CaptureFixture[str], shape: object, why: str
) -> None:
    ctx = _car(tmp_path)
    assert _main(ctx, _shape(tmp_path, shape)) == 2
    assert why in capsys.readouterr().out
    assert not (tmp_path / "backups").exists()


def test_a_busy_or_unknown_subject_is_refused(
    tmp_path: Path,
    capsys: pytest.CaptureFixture[str],
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    ctx = _car(tmp_path)
    argv = _shape(tmp_path)
    assert _main(ctx, [argv[0], "--plan", str(tmp_path / "none.json")]) == 2
    assert "cannot read the plan file" in capsys.readouterr().out
    monkeypatch.setattr(reshape_cli, "reply_in_flight", lambda *_: True)
    assert _main(ctx, argv) == 2
    assert "reply is in flight" in capsys.readouterr().out
    monkeypatch.setattr(reshape_cli, "reply_in_flight", lambda *_: False)
    gated = min(reshape_cli.GATED)
    assert _main(ctx, [gated, *argv[1:]]) == 2
    assert "cannot be reshaped" in capsys.readouterr().out
    shaped = reshape.build(ctx, "car", json.loads((tmp_path / "plan.json").read_text()))
    with pytest.raises(RequestError, match="changed meanwhile"):
        reshape_cli.apply(ctx, "car", shaped, {}, None)
    subject(ctx, "busy", modules=[module("a", status="generating")])
    with pytest.raises(RequestError, match="being drafted for a"):
        reshape.build(ctx, "busy", SHAPE)
    subject(ctx, "draft", plan_status="draft")
    with pytest.raises(RequestError, match="no approved plan"):
        reshape.build(ctx, "draft", SHAPE)
    (ctx.subjects.dir("draft") / "plan.json").unlink()
    with pytest.raises(RequestError, match="the copy has no plan"):
        reshape.drafted(ctx, "draft", {})


def test_a_new_cards_excerpt_is_checked_again(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    ctx = _car(tmp_path)
    monkeypatch.setattr(reshape.card_rules, "source_problem", lambda *_: "not found")
    shape = {"modules": [_row("a"), _row("b")]}
    with pytest.raises(RequestError, match="n1: not found"):
        reshape.build(ctx, "car", shape, reshape.Drafted({"n1": card("a", 1)}))
