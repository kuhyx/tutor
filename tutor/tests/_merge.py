# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``merge-subjects`` test support: source subjects on a faked context."""

from __future__ import annotations

from typing import TYPE_CHECKING, Any

from tutor.curriculum import merge_cli, profiles, webpages
from tutor.curriculum.records import Meta, Plan
from tutor.curriculum.subject_store import Change, write_json
from tutor.tests._cur import T0, card, module

if TYPE_CHECKING:
    from pathlib import Path

    import pytest

    from tutor.curriculum.context import Context
    from tutor.curriculum.records import CardRec, Module

PAGE = "https://example.com/{}"
SOURCES = ["design", "codebases", "llms"]
ARGS = ["--into", "goedecke", "--title", "Goedecke", *SOURCES]


def profile(name: str, **extra: Any) -> dict[str, Any]:
    raw = {"domain": f"{name} domain", "concepts": [name], "analogy": f"{name} like"}
    return profiles.generated(name, raw | extra).to_json()


def source(
    ctx: Context,
    name: str,
    created: int,
    *,
    goal: str = "",
    modules: list[Module] | None = None,
    found: dict[str, CardRec] | None = None,
    **kw: Any,
) -> None:
    """An active subject with an approved plan: ``<name>-a`` ready, ``-b`` locked."""
    mods = modules or [
        module(f"{name}-a", status="ready"),
        module(f"{name}-b", f"{name}-a"),
    ]
    plan = Plan(1, kw.pop("plan_status", "approved"), f"{name} notes", mods)
    meta = Meta(
        name.title(), goal or f"learn {name}", kw.pop("status", "active"), created
    )
    cards = (
        found
        if found is not None
        else {
            f"{name}-1": card(f"{name}-a", 1),
            f"{name}-2": card(f"{name}-a", 2, f"{name}-1"),
        }
    )
    concepts = kw.pop("concepts", [])
    change = Change(
        plan=plan, cards=cards, concepts=concepts, profile=kw.pop("profile")
    )
    ctx.subjects.commit(name, meta, change)
    where = ctx.subjects.dir(name)
    write_json(where / "paths.json", {cid: {"rev": 1, "path": {}} for cid in cards})
    assert not kw


def three(ctx: Context) -> None:
    """``codebases`` was created first, then ``llms``, then ``design``."""
    source(
        ctx,
        "design",
        T0 + 2,
        goal=f"Design: {PAGE.format('d1')} {PAGE.format('d2')}",
        profile=profile("design"),
        concepts=[{"name": "late", "at": T0 + 9}],
    )
    source(
        ctx,
        "codebases",
        T0,
        goal=f"Codebases: {PAGE.format('c1')}",
        profile=profile("codebases"),
        concepts=[{"name": "early", "at": T0 + 1}, {"name": "no time"}],
    )
    source(ctx, "llms", T0 + 1, profile=None)  # no profile, no URL: a wiki subject
    write_json(
        ctx.subjects.dir("llms") / webpages.PINS_FILE,
        {"llms-b": [PAGE.format("own")], "llms-a": "not a list"},
    )


def tree(root: Path) -> dict[str, bytes]:
    return {
        str(p.relative_to(root)): p.read_bytes()
        for p in sorted(root.rglob("*"))
        if p.is_file()
    }


def run_cli(ctx: Context, argv: list[str]) -> int:
    return merge_cli.main([*argv, "--data", str(ctx.data_dir)], lambda _: ctx)


def refused(ctx: Context, capsys: pytest.CaptureFixture[str], argv: list[str]) -> str:
    before = tree(ctx.data_dir)
    assert run_cli(ctx, argv) == 2
    assert tree(ctx.data_dir) == before
    out = capsys.readouterr().out
    assert out.startswith("refused: ")
    return out


def one(ctx: Context, **kw: Any) -> None:
    source(ctx, "design", T0, profile=profile("design"))
    source(ctx, "other", T0 + 1, profile=profile("other"), **kw)
