# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The warm Lean REPL: one process, Mathlib once, a cold compile on a crash."""

from __future__ import annotations

import shutil
import sys
from typing import TYPE_CHECKING

import pytest

from tutor.curriculum import lean_check, lean_repl
from tutor.curriculum.errors import RequestError

if TYPE_CHECKING:
    from collections.abc import Iterator
    from pathlib import Path

# Stands in for the REPL: answers each blank-line-ended JSON command.
_FAKE = """\
import json, os, sys, time
with open(os.environ["STARTS"], "a") as f:
    f.write("x")
buf = []
for line in sys.stdin:
    if line.strip():
        buf.append(line)
        continue
    if not buf:
        continue
    cmd = json.loads("".join(buf))["cmd"]
    buf = []
    if "crash" in cmd:
        sys.exit(3)
    if "hang" in cmd:
        time.sleep(30)
    if "garbage" in cmd:
        print("not json\\n", flush=True)
        continue
    out = {"env": 0}
    if "bad" in cmd:
        out["messages"] = [{"severity": "error", "pos": {"line": 2, "column": 4},
                            "endPos": None, "data": "unsolved goals"}]
    if "warn" in cmd:
        out["messages"] = [{"severity": "warning", "pos": {"line": 1, "column": 0},
                            "data": "unused variable"}]
    if "skip" in cmd:
        out["sorries"] = [{"goal": "True"}]
    print(json.dumps(out, indent=1) + "\\n", flush=True)
"""


@pytest.fixture
def fake(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Iterator[Path]:
    """A fake REPL binary, run through ``env`` (as ``lake env`` runs it)."""
    script = tmp_path / "repl"
    script.write_text(f"#!{sys.executable}\n{_FAKE}")
    script.chmod(0o755)
    starts = tmp_path / "starts"
    starts.write_text("")
    monkeypatch.setenv("STARTS", str(starts))
    monkeypatch.setattr(lean_repl, "REPL", script)
    monkeypatch.setattr(lean_check, "_lake", lambda: shutil.which("env"))
    monkeypatch.setattr(lean_check, "PROJECT", tmp_path)
    lean_repl.stop()
    yield starts
    lean_repl.stop()


def test_cards_share_one_process_and_map_errors(fake: Path) -> None:
    why = lean_check.check({"good": "theorem a : True := trivial", "bad": "bad"})
    assert why == {"bad": "Lean refused the proof: line 2:4: error: unsolved goals"}
    assert lean_check.check({"w": "warn"}) == {}  # a plain warning passes
    assert "sorry" in lean_check.check({"s": "skip"})["s"]  # a sorry the regex missed
    assert fake.read_text() == "x"  # Mathlib loaded once


def test_a_crash_compiles_the_card_cold_and_restarts(
    fake: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    seen: list[str] = []
    monkeypatch.setattr(lean_check, "_compile", lambda t: (seen.append(t), (0, ""))[1])
    assert lean_check.check({"c": "crash", "g": "garbage"}) == {}
    assert len(seen) == 2
    assert lean_check.check({"ok": "ok"}) == {}
    assert fake.read_text() == "xxx"  # a new process after each failure


def test_too_many_checks_restart_the_process(
    fake: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(lean_repl, "MAX_CMDS", 2)
    lean_check.check({str(n): "ok" for n in range(3)})
    assert fake.read_text() == "xx"


def test_a_hung_check_is_killed_and_fails_visibly(
    fake: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(lean_check, "CARD_TIMEOUT_S", 1)
    with pytest.raises(RequestError, match="took over 1 s"):
        lean_check.check({"h": "hang"})
    assert lean_check.check({"ok": "ok"}) == {}


def test_an_idle_repl_ends(fake: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(lean_repl, "IDLE_S", 0.5)
    lean_check.check({"ok": "ok"})
    proc = lean_repl._live[0].proc
    assert proc.wait(timeout=5) is not None
    assert lean_repl._live == []
