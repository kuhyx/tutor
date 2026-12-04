# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Post-mortem measurement gaps: every failure, estimated minutes, reuse, --prompt."""

from __future__ import annotations

import importlib.util
import json
from typing import TYPE_CHECKING, Any

import pytest

from tutor import sources
from tutor.curriculum.context import Context
from tutor.postmortem import cli, evidence, show, texts
from tutor.store import data_dir
from tutor.tests import _pm

if TYPE_CHECKING:
    from pathlib import Path

BODY = "function {}(nums: number[]): number {{\n  return nums.length;\n}}"


@pytest.fixture
def cur(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> Context:
    monkeypatch.setattr(sources, "CACHE_DIR", tmp_path / "src-cache")
    return Context(data_dir())


def test_every_failure_is_kept_deduped_and_capped() -> None:
    subs = [("Wrong Answer", 100 + i, f"code{i % 8}") for i in range(10)]
    _pm.history("p1", *subs, ("Compile Error", 200, "code7"), ("Accepted", 300, "ok"))
    got = evidence.solve_of("p1", done_at=50)
    assert got.tries == 11
    assert len(got.failed_statuses) == 11
    assert got.failed_codes[0] == "code7"  # newest first
    assert len(got.failed_codes) == evidence.MAX_FAILS
    _pm.history("p2", ("Wrong Answer", 1, "x" * 1500), ("Wrong Answer", 2, "y" * 1500))
    big = evidence.solve_of("p2", done_at=None)
    assert len(big.failed_codes) == 2
    _pm.history(
        "p3",
        *[("Wrong Answer", i, chr(65 + i) * 1500) for i in range(6)],
        ("Accepted", 9, "ok"),
    )
    capped = evidence.solve_of("p3", done_at=None)
    assert sum(len(c) for c in capped.failed_codes) <= evidence.MAX_FAIL_CHARS
    _pm.history("p4", ("Wrong Answer", 1, ""), ("Accepted", 9, "ok"))
    assert evidence.solve_of("p4", done_at=None).failed_codes == []


def test_minutes_are_estimated_from_submissions_and_a_start() -> None:
    _pm.history("a", ("Accepted", 1000, "a"))
    _pm.history("b", ("Wrong Answer", 1600, "b0"), ("Accepted", 1720, "b"))
    _pm.history("c", ("Accepted", 9000, "c"))
    _pm.history("d", ("Accepted", 20000, BODY.format("one")))
    _pm.history("e", ("Accepted", 30000, BODY.format("two")), ("Accepted", 30001, ""))
    _pm.history("f", ("Wrong Answer", 40000, "f"))
    sessions = data_dir() / "lc_sessions"
    sessions.mkdir(parents=True)
    (sessions / "s.json").write_text(json.dumps({"slug": "c", "created_ms": 8_700_000}))
    _pm.attempts("a", [900, 1000])
    found = evidence.settle([evidence.solve_of(s, done_at=None) for s in "fedcba"])
    by = {s.slug: s for s in found}
    assert (by["a"].minutes, by["a"].estimated) == (2, False)  # beats win
    assert (by["b"].minutes, by["b"].estimated) == (12, True)  # from a's Accepted
    assert (by["c"].minutes, by["c"].estimated) == (5, True)  # from the session
    assert by["d"].minutes is None  # one timestamp, no start nearby
    assert by["e"].reuse_of == "d"
    assert not by["e"].one_shot
    assert by["e"].row()["reuse_of"] == "d"
    assert by["f"].ac_at is None


def test_measured_text_and_totals() -> None:
    _pm.history("p1", ("Wrong Answer", 100, "x"), ("Accepted", 200, BODY.format("a")))
    _pm.history("p2", ("Accepted", 300, BODY.format("b")))
    _pm.history("p3", ("Compile Error", 10, "y"), ("Accepted", 20, "z"))
    found = evidence.settle(
        [evidence.solve_of(s, done_at=50) for s in ("p1", "p2", "p3")]
    )
    out = show.measured("u", found)
    assert "post-theory: one-shot 0/2 (0%); 1 failed (1 Wrong Answer)" in out
    assert "pre-theory: one-shot 0/1 (0%); 1 failed (1 Compile Error)" in out
    assert "p2: 0 tries, ~2 min" in out
    assert "reuse of p1" in out
    assert "failed: WA" in out
    assert show.totals([]) == "0 failed"
    row = {**found[0].row(), "used": [], "skipped": [], "instead": "", "finding": ""}
    assert show._problem({**row, "reuse_of": "zz"})[0].endswith("reuse of zz")


def test_the_prompt_carries_the_current_texts_and_all_failing_codes(
    cur: Context, capsys: pytest.CaptureFixture[str]
) -> None:
    _pm.unit_subject(cur)
    _pm.write_rows("finish", _pm.guard_row())
    _pm.history("p1", ("Wrong Answer", 1, "first"), ("Wrong Answer", 2, "second"))
    _pm.history("p2", ("Accepted", 5, "ok"))
    assert cli.main([_pm.UNIT, "--prompt"], make=lambda _d: cur) == 0
    out = capsys.readouterr().out
    assert "## /leetcode coaching skill (SKILL.md)" in out
    assert "## Tutor card-drafting prompt" in out
    assert "## Module planner prompt" in out
    assert "Last failing code:\n```\nsecond" in out
    assert "Earlier failing code 2:\n```\nfirst" in out
    assert cli.main([_pm.UNIT, "--measure"], make=lambda _d: cur) == 0
    assert "measured prefix-sums: 3 solve(s)" in capsys.readouterr().out
    assert cli.main(["other", "--prompt"], make=lambda _d: cur) == 2
    assert "no signed finish" in capsys.readouterr().out


def test_skill_text_when_the_package_is_missing_or_unreadable(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    assert texts.cap("abc", 2) == "ab\n[... cut]"
    monkeypatch.setattr(importlib.util, "find_spec", lambda _n: None)
    assert "not installed" in texts.skill()

    class Spec:
        origin = str(tmp_path / "missing" / "__init__.py")

    def spec(_n: str) -> Any:
        return Spec()

    monkeypatch.setattr(importlib.util, "find_spec", spec)
    assert "unreadable" in texts.skill()
    (tmp_path / "missing").mkdir()
    (tmp_path / "missing" / "SKILL.md").write_text("# skill", encoding="utf-8")
    assert texts.skill() == "# skill"
