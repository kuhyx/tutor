# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``merge-subjects`` refuses, and writes nothing, whenever a merge is unsafe."""

from __future__ import annotations

from pathlib import Path
from typing import Any

import pytest

from tutor.curriculum import merge, merge_cli
from tutor.curriculum.errors import RequestError
from tutor.curriculum.subject_store import write_json
from tutor.tests._cur import T0, card, make_ctx, module, taught
from tutor.tests._merge import ARGS, PAGE, SOURCES, one, refused, run_cli, three


def test_history_anywhere_refuses(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    ctx, _ = make_ctx(tmp_path / "data")
    three(ctx)
    taught(ctx, "llms", "llms-1", T0)
    sessions = ctx.data_dir / "sessions"
    sessions.mkdir()
    for n in range(7):
        (sessions / f"s{n}.jsonl").write_text('{"subject": "design"}\n')
    (sessions / "x.jsonl").write_text('{"subject": "design-x"}\n')  # another id
    (ctx.data_dir / "backups").mkdir()
    (ctx.data_dir / "backups" / "old.json").write_text('"codebases"')  # not read
    (ctx.data_dir / "sandbox").mkdir()
    (ctx.data_dir / "sandbox" / "gone").symlink_to(tmp_path / "nowhere")
    out = refused(ctx, capsys, ARGS)
    assert "design: sessions/s0.jsonl, " in out
    assert "(+2 more)" in out
    assert "llms: log.jsonl" in out
    assert "codebases" not in out
    # The new id must be unused too.
    ctx2, _ = make_ctx(tmp_path / "data2")
    three(ctx2)
    taught(ctx2, "goedecke", "x", T0)
    assert "goedecke: log.jsonl" in refused(ctx2, capsys, ARGS)


def test_an_unreadable_file_refuses(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    ctx, _ = make_ctx(tmp_path / "data")
    three(ctx)
    locked = ctx.data_dir / "locked.json"
    locked.write_text("{}")
    locked.chmod(0)
    try:
        assert run_cli(ctx, ARGS) == 2
    finally:
        locked.chmod(0o600)
    assert capsys.readouterr().out.startswith("refused: cannot read ")
    assert ctx.subjects.subjects() == sorted(SOURCES)


@pytest.mark.parametrize(
    ("argv", "says"),
    [
        (["--into", "design", "--title", "T", *SOURCES], "already exists"),
        (["--into", "Bad Id", "--title", "T", *SOURCES], "bad subject id"),
        (["--into", "new", "--title", "T", "nope", "design"], "unknown subject"),
        (["--into", "new", "--title", "T", "design", "design"], "at least two"),
        (["--into", "new", "--title", "x" * 200, *SOURCES], "title must be"),
        (["--into", "new", "--title", "T", "--goal", PAGE, *SOURCES], "no URL"),
    ],
)
def test_bad_arguments_refuse(
    tmp_path: Path, capsys: pytest.CaptureFixture[str], argv: list[str], says: str
) -> None:
    ctx, _ = make_ctx(tmp_path / "data")
    three(ctx)
    assert says in refused(ctx, capsys, argv)


def test_a_merged_away_id_is_never_reused(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    ctx, _ = make_ctx(tmp_path / "data")
    three(ctx)
    write_json(ctx.data_dir / merge.MAP_FILE, {"new": "elsewhere"})
    assert "merged away" in refused(
        ctx, capsys, ["--into", "new", "--title", "T", *SOURCES]
    )


@pytest.mark.parametrize(
    ("kw", "says"),
    [
        ({"status": "draft"}, "only active subjects"),
        ({"plan_status": "draft"}, "only active subjects"),
        (
            {"modules": [module("other-a", status="generating")], "found": {}},
            "other/other-a is generating",
        ),
        (
            {"modules": [module("design-a", status="ready")], "found": {}},
            "two subjects",
        ),
        ({"found": {"design-1": card("other-a", 1)}}, "card ids ['design-1']"),
    ],
)
def test_unsettled_or_clashing_sources_refuse(
    tmp_path: Path, capsys: pytest.CaptureFixture[str], kw: dict[str, Any], says: str
) -> None:
    ctx, _ = make_ctx(tmp_path / "data")
    one(ctx, **kw)
    argv = ["--into", "new", "--title", "T", "design", "other"]
    assert says in refused(ctx, capsys, argv)


def test_unknown_files_a_bad_profile_or_no_plan_refuse(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    ctx, _ = make_ctx(tmp_path / "data")
    one(ctx)
    argv = ["--into", "new", "--title", "T", "design", "other"]
    stray = ctx.subjects.dir("other") / "coverage.json"
    stray.write_text("{}")
    assert "files merge does not know: ['coverage.json']" in refused(ctx, capsys, argv)
    stray.unlink()
    write_json(ctx.subjects.dir("other") / "profile.json", {"domain": 1})
    assert "other: profile slots missing" in refused(ctx, capsys, argv)
    (ctx.subjects.dir("other") / "profile.json").unlink()
    (ctx.subjects.dir("other") / "plan.json").unlink()
    assert "other has no plan yet" in refused(ctx, capsys, argv)


def test_a_reply_in_flight_refuses_but_a_dry_run_goes_on(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    ctx, _ = make_ctx(tmp_path / "data")
    three(ctx)
    sessions = ctx.data_dir / "sessions"
    sessions.mkdir()
    (sessions / "20261206-090000-abcd.jsonl").write_text('{"type": "learner"}\n')
    assert "reply is in flight" in refused(ctx, capsys, ARGS)
    assert run_cli(ctx, [*ARGS, "--dry-run"]) == 0


def test_the_live_data_dir_waits_for_a_release_that_knows_merging(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    live = Path.home() / ".local/share/tutor"
    ctx, _ = make_ctx(live)
    three(ctx)
    assert "deploy this checkout first" in refused(ctx, capsys, ARGS)
    release = Path.home() / ".local/lib/tutor-live/current/tutor/curriculum"
    release.mkdir(parents=True)
    (release / "merge.py").write_text("")
    assert merge_cli.live_release_ready(live)
    assert merge_cli.live_release_ready(tmp_path)
    assert run_cli(ctx, ARGS) == 0


def test_apply_refuses_a_source_changed_or_a_target_made_meanwhile(
    tmp_path: Path,
) -> None:
    ctx, _ = make_ctx(tmp_path / "data")
    three(ctx)
    merged, parts, before = merge_cli.prepare(ctx, "goedecke", "G", None, SOURCES)
    tmp = ctx.subjects.base / ".merge-goedecke.tmp"
    tmp.mkdir()
    (tmp / "junk").write_text("a crashed run's")
    (ctx.subjects.dir("llms") / "paths.json").write_text("{}")  # the server wrote
    with pytest.raises(RequestError, match="a source changed"):
        merge_cli.apply(ctx, merged, parts, before)
    assert not tmp.exists()
    assert ctx.subjects.subjects() == sorted(SOURCES)
    merged, parts, before = merge_cli.prepare(ctx, "goedecke", "G", None, SOURCES)
    ctx.subjects.dir("goedecke").mkdir()
    with pytest.raises(RequestError, match="appeared meanwhile"):
        merge_cli.apply(ctx, merged, parts, before)
