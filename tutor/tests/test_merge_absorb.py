# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``merge-subjects`` into one of the sources: ids, files and history stay."""

from __future__ import annotations

import json
from typing import TYPE_CHECKING, Any

import pytest

from tutor.curriculum import absorb, draw_ledger, merge, merge_cli, module_state
from tutor.curriculum.errors import RequestError
from tutor.curriculum.ids import ulid
from tutor.curriculum.subject_store import Change, write_json
from tutor.tests._cur import T0, D, H, card, make_ctx, module, review, taught
from tutor.tests._merge import PAGE, profile, refused, run_cli, source, tree

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.curriculum.context import Context

PHONE = "2e7ce595-0c43-44c0-aa10-937999a5212f"
INTO = ["--into", "llms", "--title", "LLMs and agents", "agents", "llms"]


def two(ctx: Context, **kw: Any) -> None:
    """``llms`` (the survivor, older) and ``agents``, which it absorbs."""
    source(
        ctx,
        "llms",
        T0,
        profile=profile("llms"),
        concepts=[{"name": "token", "card": "llms-1", "at": T0}],
    )
    source(
        ctx,
        "agents",
        T0 + 1,
        goal=f"Agents: {PAGE.format('a')}",
        profile=profile("agents"),
        **kw,
    )


def add(ctx: Context, kind: str, at: int, dev: str, **fields: Any) -> str:
    """Append one raw event; returns its eid."""
    eid = ulid(at)
    ctx.log.append([{"dev": dev, "eid": eid, "k": kind, "at": at, **fields}])
    return eid


def studied(ctx: Context) -> None:
    """``agents``: a card taught and reviewed on the phone, one review undone."""
    taught(ctx, "agents", "agents-1", T0 - 9 * D)
    at = T0 - 8 * D
    add(ctx, "review", at, PHONE, s="agents", c="agents-1", r=3, rev=1, dur_ms=9000)
    of = add(ctx, "review", at + H, PHONE, s="agents", c="agents-1", r=1, rev=1)
    add(ctx, "review_undo", at + 2 * H, PHONE, s="agents", c="agents-1", of=of)
    # A drill pick by the worker, and an undo of a review nobody has.
    review(ctx, "agents", "agents-1", at + 3 * H, 3, dev=ctx.device)
    lost = ulid(at)
    add(ctx, "review_undo", at + 4 * H, PHONE, s="agents", c="agents-1", of=lost)


def test_the_survivor_keeps_its_id_and_takes_modules_and_history(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    ctx, _ = make_ctx(tmp_path / "data")
    two(ctx)
    studied(ctx)
    taught(ctx, "llms", "llms-1", T0 - 5 * D)
    for name in ("llms", "agents"):
        write_json(ctx.subjects.dir(name) / "coverage.json", {f"{name}-a": {"n": 1}})
    draw_ledger.note(ctx, "agents", ["agents-1", "gone"])
    old, state = ctx.subjects.need_meta("llms"), ctx.fold().card("agents", "agents-1")
    before, had = tree(ctx.subjects.base), ctx.log.read()

    assert run_cli(ctx, [*INTO, "--dry-run"]) == 0
    assert "copy 5 events to llms" in capsys.readouterr().out
    assert tree(ctx.subjects.base) == before
    assert run_cli(ctx, INTO) == 0

    meta, plan = ctx.subjects.need_meta("llms"), ctx.subjects.plan("llms")
    assert plan is not None
    assert (meta.title, meta.created) == ("LLMs and agents", old.created)
    assert (meta.rev, meta.plan_rev, plan.rev) == (old.rev + 1, 2, 2)
    assert [m.id for m in plan.modules] == ["llms-a", "llms-b", "agents-a", "agents-b"]
    assert set(ctx.subjects.cards("llms")) >= {"llms-1", "agents-1"}
    where = ctx.subjects.dir("llms")
    assert set(json.loads((where / "coverage.json").read_text())) == {
        "llms-a",
        "agents-a",
    }
    # The history is there a second time, and the first is masked.
    assert ctx.fold().card("llms", "agents-1") == state
    assert state.taught
    assert "agents" in ctx.archived()
    new = ctx.log.read()[len(had) :]
    copied = [e for e in new if e["k"] != "subject_archive"]
    assert [e["k"] for e in copied] == [
        "taught",
        "review",
        "review",
        "review_undo",
        "review",
    ]
    assert {e["dev"] for e in copied} == {
        absorb.merged_dev("llms", dev) for dev in (ctx.device, PHONE)
    }
    assert copied[3]["of"] == copied[2]["eid"]
    assert copied[4]["src"] == "drill"  # its device taught, the copy's did too
    assert not any("dur_ms" in e for e in copied)  # those minutes were paid
    assert [e["eid"] for e in copied] == sorted(e["eid"] for e in copied)
    # What is keyed on a subject elsewhere, and the way back.
    assert "llms/agents-1" in draw_ledger.asked(ctx)
    assert "llms/gone" not in draw_ledger.asked(ctx)
    assert merge.redirects(ctx.data_dir) == {"agents": "llms"}
    assert ctx.subjects.subjects() == ["llms"]
    (backup,) = (ctx.data_dir / "backups").iterdir()
    note = (backup / "UNDO.txt").read_text()
    assert f"mv {backup}/llms " in note
    assert "unarchive agents" in note
    assert "unarchive llms" not in note
    kept = {k: v for k, v in tree(backup).items() if k != "UNDO.txt"}
    assert kept == {k: v for k, v in before.items() if k in kept}
    assert {k.partition("/")[0] for k in kept} == {"llms", "agents"}


def test_a_second_merge_into_the_same_subject_carries_the_copies(
    tmp_path: Path,
) -> None:
    ctx, _ = make_ctx(tmp_path / "data")
    two(ctx)
    source(ctx, "tools", T0 + 2, profile=profile("tools"))
    studied(ctx)
    taught(ctx, "tools", "tools-1", T0 - 2 * D)
    state = ctx.fold().card("agents", "agents-1")
    assert run_cli(ctx, INTO) == 0
    assert run_cli(ctx, ["--into", "llms", "--title", "All", "llms", "tools"]) == 0
    folded = ctx.fold()
    assert folded.card("llms", "agents-1") == state
    assert folded.taught_ids("llms") == {"agents-1", "tools-1"}
    devs = [e["eid"] for e in ctx.log.read() if e["dev"].startswith(absorb.DEV_PREFIX)]
    assert devs == sorted(devs)  # one device per source device, keys only rise
    plan = ctx.subjects.plan("llms")
    assert plan is not None
    assert (plan.rev, len(plan.modules)) == (3, 6)


def test_needs_between_the_sources_turn_into_modules_and_order(
    tmp_path: Path,
) -> None:
    ctx, _ = make_ctx(tmp_path / "data")
    needs = ["agents", "agents/agents-a", "elsewhere"]
    source(
        ctx,
        "llms",
        T0,
        profile=profile("llms"),
        modules=[
            module("llms-a", status="ready", needs=needs, waiting=["agents"]),
            module("llms-b", "llms-a"),
        ],
    )
    source(ctx, "agents", T0 + 1, profile=profile("agents"))
    assert run_cli(ctx, INTO) == 0
    plan = ctx.subjects.plan("llms")
    assert plan is not None
    # The needed one first, though it is younger.
    assert [m.id for m in plan.modules] == ["agents-a", "agents-b", "llms-a", "llms-b"]
    # A whole source is its last module: on all of ``llms`` it would wait for itself.
    assert plan.modules[2].needs == ["llms/agents-b", "llms/agents-a", "elsewhere"]
    assert plan.modules[2].waiting == ["llms/agents-b"]


def test_sources_that_need_each_other_stay_in_creation_order(tmp_path: Path) -> None:
    ctx, _ = make_ctx(tmp_path / "data")
    for n, (name, other) in enumerate((("llms", "agents"), ("agents", "llms"))):
        mods = [module(f"{name}-a", status="ready", needs=[other])]
        source(ctx, name, T0 + n, profile=profile(name), modules=mods, found={})
    parts = [merge.read(ctx.subjects, s) for s in ("agents", "llms")]
    assert [p.subject for p in merge.ordered(parts)] == ["llms", "agents"]


def twin(ctx: Context, **kw: Any) -> None:
    """``agents`` also holds ``llms-1``."""
    source(ctx, "llms", T0, profile=profile("llms"), concepts=[{"name": "x"}])
    found = {"llms-1": card("agents-a", 1, **kw), "agents-1": card("agents-a", 2)}
    named = [{"name": "x"}, {"name": "y"}]
    source(
        ctx, "agents", T0 + 1, profile=profile("agents"), found=found, concepts=named
    )
    plan = ctx.subjects.plan("agents")
    assert plan is not None
    plan.modules[0].cards = 2
    ctx.subjects.commit("agents", ctx.subjects.need_meta("agents"), Change(plan=plan))


@pytest.mark.parametrize("both", [True, False])
def test_a_card_both_have_is_kept_once_with_one_history(
    tmp_path: Path, *, both: bool
) -> None:
    ctx, _ = make_ctx(tmp_path / "data")
    twin(ctx)
    taught(ctx, "agents", "llms-1", T0 - 5 * D)
    if both:
        taught(ctx, "llms", "llms-1", T0 - 3 * D, 1)
    assert run_cli(ctx, INTO) == 0
    assert ctx.subjects.cards("llms")["llms-1"].module == "llms-a"
    plan = ctx.subjects.plan("llms")
    assert plan is not None
    assert {m.id: m.cards for m in plan.modules}["agents-a"] == 1
    assert [c["name"] for c in ctx.subjects.concepts("llms")] == ["x", "y"]
    # The survivor's own history wins; without one, the absorbed one is taken.
    at = T0 - (3 if both else 5) * D
    assert ctx.fold().card("llms", "llms-1").taught_at == at


def test_the_same_id_on_another_card_refuses(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    ctx, _ = make_ctx(tmp_path / "data")
    twin(ctx, back="It is another thing.")
    assert "card ids ['llms-1'] are in two subjects" in refused(ctx, capsys, INTO)


def test_a_third_subject_or_a_live_file_that_names_an_absorbed_one_refuses(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    ctx, _ = make_ctx(tmp_path / "data")
    two(ctx)
    mods = [module("third-a", status="ready", needs=["agents/agents-b"])]
    source(ctx, "third", T0, profile=profile("third"), modules=mods, found={})
    source(ctx, "bare", T0, profile=profile("bare"))
    (ctx.subjects.dir("bare") / "plan.json").unlink()  # still being drafted
    said = "third/third-a needs ['agents']; merge third too, or edit it"
    assert said in refused(ctx, capsys, INTO)
    ctx.subjects.commit(
        "third",
        ctx.subjects.need_meta("third"),
        Change(plan=merge.Plan(2, "approved", "", [module("third-a")])),
    )
    write_json(ctx.data_dir / "practice" / "one.json", {"subject": "agents"})
    write_json(ctx.data_dir / "ledger.json", {"subject": "agents"})  # the past: fine
    assert "agents: practice/one.json" in refused(ctx, capsys, INTO)
    write_json(ctx.data_dir / "practice" / "one.json", {"subject": "llms"})
    assert run_cli(ctx, INTO) == 0  # the survivor may be named anywhere


def test_an_open_session_refuses_until_it_was_left_for_a_day(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    ctx, fakes = make_ctx(tmp_path / "data")
    two(ctx)
    path = ctx.data_dir / "sessions" / "20261206-090000-abcd.jsonl"
    path.parent.mkdir()
    turn = {"message": "hi", "phase": "teach", "checkpoint": False}
    lines = [
        {"type": "start", "card": "agents-1", "subject": "agents", "t": T0 / 1000},
        {"type": "tutor", "t": T0 / 1000, "turn": turn},
    ]
    path.write_text("".join(json.dumps(line) + "\n" for line in lines))
    used = int(path.stat().st_mtime * 1000)
    fakes.now[0] = used + 23 * H
    said = "session 20261206-090000-abcd is open on agents"
    assert said in refused(ctx, capsys, INTO)
    fakes.now[0] = used + 25 * H
    assert run_cli(ctx, INTO) == 0


def test_a_gated_subject_gets_its_signed_rows(tmp_path: Path) -> None:
    into, gone = (
        "leetcode-easy-algorithms-in-typescript",
        "javascript-and-pandas-for-leetcode-easy",
    )
    ctx, _ = make_ctx(tmp_path / "data")
    for n, (name, mod) in enumerate(((into, "scans"), (gone, "closures"))):
        source(
            ctx,
            name,
            T0 + n,
            profile=profile(name),
            modules=[module(mod, status="ready")],
            found={f"{mod}-1": card(mod, 1)},
        )
    assert run_cli(ctx, ["--into", into, "--title", "LeetCode", into, gone]) == 0
    raw = json.loads((ctx.data_dir / "module_state.json").read_text())
    rows = {(r["detail"]["subject"], r["detail"]["module"]) for r in raw["entries"]}
    assert (into, "closures") in rows
    held = json.loads((ctx.data_dir / module_state.HELD_FILE).read_text())["subjects"]
    assert set(held[into]) == {"scans", "closures"}
    assert not held.get(gone)


def test_a_copy_that_folds_differently_writes_nothing(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    ctx, _ = make_ctx(tmp_path / "data")
    two(ctx)
    studied(ctx)
    merged, parts, before = merge_cli.prepare(
        ctx, "llms", "T", None, ["llms", "agents"]
    )
    monkeypatch.setattr(absorb, "copies", lambda *_: [])
    had = tree(ctx.subjects.base)
    with pytest.raises(RequestError, match=r"\['agents/agents-1'\] does not give"):
        merge_cli.apply(ctx, merged, parts, before)
    assert tree(ctx.subjects.base) == had
    assert not (ctx.data_dir / "backups").exists()
