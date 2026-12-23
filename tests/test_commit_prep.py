# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``commit-prep``: the stamping calls the no-limit runner runs before it commits.

Ticket e3dab91f: the runner's pin bump touches ``pyproject.toml``, which the
pytest commit hook refuses without a pass stamp, so every bump commit was red.
``scripts/commit_prep.sh`` lists the calls (``pytest_stamp.py steps``) that
stamp the staged tree, one per line, each under 60 s.
"""

from __future__ import annotations

from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
STAMP = ROOT / "scripts" / "pytest_stamp.py"


def _git(repo: Path, *args: str) -> None:
    subprocess.run(["git", *args], cwd=repo, check=True, capture_output=True)


def _steps(repo: Path) -> list[str]:
    out = subprocess.run(
        [sys.executable, str(STAMP), "steps"],
        cwd=repo,
        check=True,
        capture_output=True,
        text=True,
    )
    return out.stdout.splitlines()


def _repo(tmp_path: Path, tests: int) -> Path:
    _git(tmp_path, "init", "-q")
    (tmp_path / "tests").mkdir()
    for i in range(tests):
        (tmp_path / "tests" / f"test_{i}.py").write_text(f"X = {i}\n", encoding="utf-8")
    (tmp_path / "pyproject.toml").write_text("[project]\n", encoding="utf-8")
    return tmp_path


def test_nothing_staged_needs_no_step(tmp_path: Path) -> None:
    assert _steps(_repo(tmp_path, 3)) == []


def test_a_dart_only_commit_runs_no_chunk(tmp_path: Path) -> None:
    repo = _repo(tmp_path, 17)
    (repo / "main.dart").write_text("void main() {}\n", encoding="utf-8")
    _git(repo, "add", "main.dart")
    out = subprocess.run(
        [sys.executable, str(STAMP), "run"],
        cwd=repo,
        check=False,
        capture_output=True,
        text=True,
    )
    said = out.stdout + out.stderr
    assert out.returncode == 0, said
    assert "no stamp needed" in said
    assert "chunk" not in said


def test_a_staged_pyproject_lists_one_call_per_chunk(tmp_path: Path) -> None:
    repo = _repo(tmp_path, 17)  # 16 files per chunk: two chunks
    _git(repo, "add", "-A")
    run = ".venv/bin/python scripts/pytest_stamp.py run"
    assert _steps(repo) == [f"{run} --chunk 1 || [ $? -eq 75 ]", f"{run} --chunk 2"]


def test_the_runner_finds_the_bullet() -> None:
    text = (ROOT / "CLAUDE.md").read_text(encoding="utf-8")
    assert "- commit-prep: `scripts/commit_prep.sh`" in text
    assert (ROOT / "scripts" / "commit_prep.sh").stat().st_mode & 0o111
