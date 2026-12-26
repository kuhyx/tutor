# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Lean proofs on cards: compiled in one batch, each error back to its card."""

from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess

import pytest

from tutor.curriculum import card_style, lean_check, lean_repl, vet
from tutor.curriculum.errors import RequestError
from tutor.tests.test_vet import _batch, item, ok

GOOD = (
    "import Mathlib\n\ntheorem t (n : Nat) :\n    ∃ p, n ≤ p ∧ p.Prime :=\n"
    "  Nat.exists_infinite_primes n"
)
BAD = "theorem w (n : Nat) : n + 1 = n := by\n  simp"


def _fake(monkeypatch: pytest.MonkeyPatch, *outs: tuple[int, str]) -> list[str]:
    """Stub Lean: each compile returns the next (exit code, messages)."""
    seen: list[str] = []
    left = list(outs)

    def compile_(text: str) -> tuple[int, str]:
        seen.append(text)
        return left.pop(0)

    monkeypatch.setattr(lean_check, "_compile", compile_)
    monkeypatch.setattr(lean_repl, "ready", lambda: False)  # the cold path
    return seen


def test_wanted_only_for_code_check_lean() -> None:
    assert lean_check.wanted({"code_check": "lean"})
    assert not lean_check.wanted({"code_check": "python"})
    assert not lean_check.wanted(None)


def test_one_compile_maps_each_error_to_its_card(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    # File: import, namespace, GOOD (3-5: its import dropped), end, namespace, BAD (8-9).
    out = "card.lean:8:37: error: unsolved goals\nn : Nat\n⊢ False\n"
    seen = _fake(monkeypatch, (1, out))
    why = lean_check.check({"good": GOOD, "bad": BAD})
    assert why == {
        "bad": "Lean refused the proof: line 1:37: error: unsolved goals\nn : Nat\n⊢ False"
    }
    assert seen[0].count("import Mathlib") == 1  # the card's own import is dropped
    assert "namespace TutorCard1\ntheorem w" in seen[0]


def test_sorry_empty_and_cheats_fail_without_a_compile(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    _fake(monkeypatch)  # any compile would pop from an empty list
    why = lean_check.check(
        {"s": "theorem x : 1 = 2 := by sorry", "e": " ", "a": "axiom h : 1 = 2"}
    )
    assert set(why) == {"s", "e", "a"}
    assert "`sorry`" in why["s"]
    assert "no Lean proof" in why["e"]


def test_a_sorry_warning_fails_the_card(monkeypatch: pytest.MonkeyPatch) -> None:
    _fake(monkeypatch, (0, "card.lean:3:8: warning: declaration uses 'sorry'\n"))
    assert "sorry" in lean_check.check({"g": GOOD})["g"]


def test_a_card_that_breaks_the_shared_file_is_compiled_alone(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    seen = _fake(
        monkeypatch,
        (1, "card.lean:12:0: error: unterminated comment\n"),  # past every card
        (0, ""),
        (1, "card.lean:2:0: error: unterminated comment\n"),
    )
    why = lean_check.check({"good": GOOD, "open": "/- oops\ntheorem y : 1 = 1 := rfl"})
    assert why == {
        "open": "Lean refused the proof: line 1:0: error: unterminated comment"
    }
    assert len(seen) == 3


def test_an_ordinary_warning_does_not_fail_the_card(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    _fake(monkeypatch, (0, "card.lean:3:8: warning: unused variable `n`\n"))
    assert lean_check.check({"g": GOOD}) == {}


def test_a_failed_compile_with_no_card_message_is_compiled_alone(
    monkeypatch: pytest.MonkeyPatch, caplog: pytest.LogCaptureFixture
) -> None:
    seen = _fake(monkeypatch, (1, "lake: boom\n"), (0, ""))  # batch, then the card
    assert lean_check.check({"g": GOOD}) == {}
    assert len(seen) == 2
    assert "lean failed with no card message" in caplog.text


def test_no_toolchain_fails_visibly(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    monkeypatch.setattr(lean_check, "PROJECT", tmp_path / "none")
    with pytest.raises(RequestError, match="Lean is not installed"):
        lean_check.check({"g": GOOD})


def test_vet_repairs_a_refused_proof_with_leans_error(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    ctx, fakes, batch = _batch(tmp_path, lean=True, style="Prove it in Lean 4.")
    out = "card.lean:3:0: error: unknown identifier 'oops'\n"
    _fake(monkeypatch, (1, out), (0, ""), (0, ""))  # p, its repair, q
    fixed = item("p", code=GOOD, fixes="p")
    fakes.replies = [{"cards": [fixed]}, ok("p"), ok("q")]
    got = vet.vet(ctx, batch, [item("p", code="oops"), item("q", code=GOOD)])
    assert list(got.kept) == ["p", "q"]
    repair_prompt, judge_prompt = fakes.prompts[0][1], fakes.prompts[1][1]
    assert "unknown identifier 'oops'" in repair_prompt
    assert f"{card_style.HEAD}:\nProve it in Lean 4." in judge_prompt
    assert "Prove it in Lean 4." in repair_prompt


def test_vet_skips_lean_on_other_subjects(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    ctx, fakes, batch = _batch(tmp_path)
    _fake(monkeypatch)
    fakes.replies = [ok("p")]
    assert list(vet.vet(ctx, batch, [item("p", code="x = 1")]).kept) == ["p"]
    assert card_style.HEAD not in fakes.prompts[0][1]


def _fake_project(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    """A project dir that looks like a Lake project, with a `lake` on PATH."""
    (tmp_path / "lakefile.toml").write_text("", encoding="utf-8")
    monkeypatch.setattr(lean_check, "PROJECT", tmp_path)
    monkeypatch.setattr(shutil, "which", lambda _name: "/bin/lake")


def test_compile_runs_lake_and_names_the_file_card_lean(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    _fake_project(monkeypatch, tmp_path)
    seen: list[str] = []

    def run(cmd: list[str], **_kw: object) -> subprocess.CompletedProcess[str]:
        seen.append(Path(cmd[-1]).read_text(encoding="utf-8"))
        return subprocess.CompletedProcess(cmd, 1, f"{cmd[-1]}:1:0: error: x\n", "e")

    monkeypatch.setattr(subprocess, "run", run)
    code, out = lean_check._compile("theorem t : 1 = 1 := rfl")
    assert (code, out) == (1, "card.lean:1:0: error: x\ne")
    assert seen == ["theorem t : 1 = 1 := rfl"]
    assert list(tmp_path.glob("tutor_check_*")) == []  # the temp file is gone


def test_compile_timeout_fails_visibly_and_cleans_up(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    _fake_project(monkeypatch, tmp_path)

    def run(cmd: list[str], **_kw: object) -> subprocess.CompletedProcess[str]:
        raise subprocess.TimeoutExpired(cmd, 1)

    monkeypatch.setattr(subprocess, "run", run)
    with pytest.raises(RequestError, match="Lean took over"):
        lean_check._compile("a\nb")
    assert list(tmp_path.glob("tutor_check_*")) == []


# Needs the real Lean + Mathlib toolchain (~35 s: Mathlib loads), far past the
# fast selection's 55 s chunk cap at load: the `toolchain` mark keeps it out of
# the chunked hook run; the plain `pytest -q` (CI authority) still runs it.
@pytest.mark.toolchain
@pytest.mark.skipif(
    not (lean_check.PROJECT / "lakefile.toml").exists()
    or not (shutil.which("lake") or lean_check.LAKE.exists()),
    reason="no Lean + Mathlib toolchain on this machine",
)
def test_real_lean_compiles_a_proof_and_refuses_a_wrong_one(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    # The sandbox moves HOME, and elan looks for its toolchains there: without
    # this it downloaded all 3.3 GB again each run (OOM-killed, 2026-12-25).
    if "ELAN_HOME" not in os.environ:
        monkeypatch.setenv("ELAN_HOME", str(lean_check.LAKE.parents[1]))
    why = lean_check.check({"good": GOOD, "bad": BAD})
    assert not (Path.home() / ".elan").exists()
    assert list(why) == ["bad"]
    assert "unsolved goals" in why["bad"]
