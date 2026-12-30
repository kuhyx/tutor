# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``merge-subjects``: whole subjects without history become one."""

from __future__ import annotations

from dataclasses import replace
import json
import os
import time
from typing import TYPE_CHECKING

import pytest

from tutor import __main__ as tutor_main
from tutor.curriculum import merge, merge_cli, merge_undo, profiles, webpages
from tutor.curriculum.advance import fold_and_advance
from tutor.curriculum.errors import RequestError
from tutor.curriculum.eventlog import ARCHIVE
from tutor.curriculum.records import MAX_NOTES, Meta
from tutor.curriculum.source import SubjectSource
from tutor.curriculum.subject_store import write_json
from tutor.store import Store
from tutor.tests._cur import T0, D, card, make_ctx
from tutor.tests._merge import ARGS, PAGE, SOURCES, one, run_cli, three, tree

if TYPE_CHECKING:
    from pathlib import Path


def test_merge_builds_one_subject_and_moves_the_sources_away(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    ctx, fakes = make_ctx(tmp_path / "data")
    three(ctx)
    before = {s: tree(ctx.subjects.dir(s)) for s in SOURCES}
    fakes.now[0] = T0 + D
    assert run_cli(ctx, ARGS) == 0
    out = capsys.readouterr().out
    assert out.startswith("merged\n")
    assert ctx.subjects.subjects() == ["goedecke"]
    backup = next((ctx.data_dir / "backups").iterdir())
    assert backup.name.startswith("merge-")
    assert backup.name.endswith("-goedecke")
    for name in SOURCES:  # moved unchanged, never deleted
        assert tree(backup / name) == before[name]
    assert f"undo: {backup / 'UNDO.txt'}" in out
    note = (backup / "UNDO.txt").read_text()
    assert "subject archive goedecke" in note
    assert f"mv {backup}/llms {ctx.data_dir}/subjects/llms" in note
    assert "subject unarchive design" in note
    assert "design: design notes" in note
    # The plan: creation order, ids, requires and statuses kept.
    plan = ctx.subjects.plan("goedecke")
    assert plan is not None
    assert [(m.id, m.status, m.requires) for m in plan.modules] == [
        ("codebases-a", "ready", []),
        ("codebases-b", "locked", ["codebases-a"]),
        ("llms-a", "ready", []),
        ("llms-b", "locked", ["llms-a"]),
        ("design-a", "ready", []),
        ("design-b", "locked", ["design-a"]),
    ]
    assert (plan.rev, plan.status, plan.history) == (1, "approved", [])
    assert plan.notes.endswith("Codebases (2); Llms (2); Design (2)")
    meta = ctx.subjects.need_meta("goedecke")
    assert (meta.title, meta.status, meta.created, meta.rev, meta.plan_rev) == (
        "Goedecke",
        "active",
        T0,
        1,
        1,
    )
    assert meta.goal == "Goedecke: Codebases; Llms; Design"
    cards = ctx.subjects.cards("goedecke")
    assert list(cards) == [
        f"{s}-{n}" for s in ("codebases", "llms", "design") for n in (1, 2)
    ]
    assert cards["design-2"].requires == ["design-1"]
    where = ctx.subjects.dir("goedecke")
    assert set(json.loads((where / "paths.json").read_text())) == set(cards)
    assert [c["name"] for c in ctx.subjects.concepts("goedecke")] == [
        "no time",
        "early",
        "late",
    ]
    # Each module keeps its own subject's pages; a wiki subject's stay unpinned.
    assert webpages.module_pins(where, "design-b") == (
        PAGE.format("d1"),
        PAGE.format("d2"),
    )
    assert webpages.module_pins(where, "codebases-a") == (PAGE.format("c1"),)
    assert webpages.module_pins(where, "llms-b") == (PAGE.format("own"),)
    assert webpages.module_pins(where, "llms-a") == ()


def test_the_merged_subject_teaches_and_the_sources_are_archived(
    tmp_path: Path,
) -> None:
    ctx, fakes = make_ctx(tmp_path / "data")
    three(ctx)
    fakes.now[0] = T0 + D
    assert run_cli(ctx, ARGS) == 0
    # Differing slots joined or generic, equal ones kept.
    slots = profiles.Profile.from_json(ctx.subjects.profile_raw("goedecke") or {}).slots
    generic = profiles.generated("llms", {}).slots
    assert slots["domain"] == f"codebases domain; {generic['domain']}; design domain"
    assert slots["concepts"] == f'"codebases", {generic["concepts"]}, "design"'
    assert slots["analogy"] == "concrete everyday analogies"
    assert slots["check_rule"] == generic["check_rule"]
    # The existing removal path, and the map for Home's pick.
    events = ctx.log.read()
    assert [(e["k"], e["s"], e["at"]) for e in events] == [
        (ARCHIVE, s, T0 + D) for s in SOURCES
    ]
    assert ctx.archived() == set(SOURCES)
    assert merge.redirects(ctx.data_dir) == dict.fromkeys(SOURCES, "goedecke")
    # It loads, folds to itself and teaches its first card first.
    assert fold_and_advance(ctx) == {"changed": [], "generate": []}
    source = SubjectSource(Store(ctx.data_dir), ctx, "goedecke")
    assert source.pick(None).id == "codebases-1"
    with pytest.raises(RequestError) as err:
        source.pick("llms-1")  # the module gate: earlier open modules first
    assert err.value.code == "locked"


def test_dry_run_prints_the_plan_and_writes_nothing(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    ctx, _ = make_ctx(tmp_path / "data")
    three(ctx)
    (ctx.data_dir / "device_id").write_text("dev-pc\n")  # Context would mint one
    before = tree(ctx.data_dir)
    assert tutor_main.main(["merge-subjects", *ARGS, "--dry-run"]) == 0
    assert tree(ctx.data_dir) == before
    out = capsys.readouterr().out
    assert out.startswith("dry run, nothing written\n")
    assert "6 modules, 6 cards, 6 paths, 3 concepts, 5 modules pinned" in out
    assert "    codebases-b: locked, 0 cards requires ['codebases-a']" in out
    assert "  move subjects/design -> " in out
    assert "append 3 subject_archive events" in out


def test_backup_dirs_never_collide(tmp_path: Path) -> None:
    first = merge_undo.backup_dir(tmp_path, "x", T0)
    first.mkdir(parents=True)
    second = merge_undo.backup_dir(tmp_path, "x", T0)
    assert second.name == f"{first.name}-2"
    stamp = time.strftime("%Y%m%d-%H%M%S", time.localtime(T0 / 1000))
    assert first.name == f"merge-{stamp}-x"


def test_long_notes_are_clipped_and_build_checks_the_id(tmp_path: Path) -> None:
    ctx, _ = make_ctx(tmp_path / "data")
    one(ctx)
    parts = [merge.read(ctx.subjects, s) for s in ("design", "other")]
    parts = [replace(p, meta=Meta("t" * 120, "g", "active", T0)) for p in parts * 3]
    notes = merge._notes(parts, T0)  # the clip only shows on many long titles
    assert len(notes) == MAX_NOTES
    assert notes.endswith("...")
    with pytest.raises(RequestError, match="bad subject id"):
        merge.build("Bad Id", "T", "g", parts[:2], T0)


def test_a_card_of_no_module_goes_last(tmp_path: Path) -> None:
    ctx, _ = make_ctx(tmp_path / "data")
    one(ctx, found={"stray": card("gone", 1), "other-1": card("other-a", 1)})
    parts = [merge.read(ctx.subjects, s) for s in ("design", "other")]
    merged = merge.build("new", "T", "g", parts, T0)
    cards = merged.files()["cards.json"]
    assert isinstance(cards, dict)
    assert list(cards)[-1] == "stray"


def test_redirects_follow_chains_and_skip_junk(tmp_path: Path) -> None:
    assert merge.redirects(tmp_path) == {}
    write_json(tmp_path / merge.MAP_FILE, ["not", "a", "map"])
    assert merge.redirects(tmp_path) == {}
    write_json(tmp_path / merge.MAP_FILE, {"a": "b", "b": "c", "Bad": "c", "d": 1})
    assert merge.redirects(tmp_path) == {"a": "b", "b": "c"}
    assert merge.resolve(tmp_path, "a") == "c"
    assert merge.resolve(tmp_path, "z") == "z"
    # A later merge of ``c`` moves every entry that pointed at it.
    assert merge.remember(tmp_path, ["c"], "d") == {"a": "b", "b": "d", "c": "d"}
    write_json(tmp_path / merge.MAP_FILE, {"x": "y", "y": "x"})
    assert merge.resolve(tmp_path, "x") in {"x", "y"}  # a loop ends


def test_module_pins_reads_only_https_lists(tmp_path: Path) -> None:
    assert webpages.module_pins(tmp_path, "m") == ()
    write_json(tmp_path / webpages.PINS_FILE, ["m"])
    assert webpages.module_pins(tmp_path, "m") == ()
    write_json(
        tmp_path / webpages.PINS_FILE,
        {"m": ["http://plain.example", 3, PAGE.format("a"), PAGE.format("a")]},
    )
    assert webpages.module_pins(tmp_path, "m") == (PAGE.format("a"),)


def test_the_cli_is_wired_and_a_fifo_is_not_read(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    assert tutor_main.TOOLS["merge-subjects"] is merge_cli
    ctx, _ = make_ctx(tmp_path / "data")
    three(ctx)
    os.mkfifo(ctx.data_dir / "pipe")  # reading it would block forever
    assert run_cli(ctx, [*ARGS, "--dry-run"]) == 0
    assert "dry run" in capsys.readouterr().out
