# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Which tutor the units start: the Dart program, or Python, the way back."""

from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess

import pytest

ROOT = Path(__file__).resolve().parents[2]
SERVE = ("--port", "8778")


def _stub(path: Path, body: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(f"#!/bin/sh\n{body}\n", encoding="utf-8")
    path.chmod(0o755)


class Pc:
    """A home with one release, whose two programs say who they are."""

    def __init__(self, home: Path) -> None:
        self.home = home
        live = home / ".local/lib/tutor-live"
        self.release = live / "releases/1"
        self.program = self.release / "server/bin/tutor"
        _stub(self.program, 'echo "dart $@"')
        _stub(home / "python", 'echo "python $(pwd) $@"')
        _stub(home / "bin/systemctl", f'echo "$@" >> "{home}/systemctl.log"')
        (self.release / "scripts").mkdir()
        for name in ("tutor_program.sh", "pc_side.sh"):
            shutil.copy(ROOT / "scripts" / name, self.release / "scripts" / name)
        (live / "current").symlink_to(self.release)
        self.side = home / ".config/tutor/python_side"

    def run(self, script: str, *args: str) -> subprocess.CompletedProcess[str]:
        """Run a script of the live release, by the path that the units use."""
        env = {
            "HOME": str(self.home),
            "PATH": f"{self.home / 'bin'}:{os.environ['PATH']}",
            "TUTOR_PYTHON": str(self.home / "python"),
        }
        path = self.home / ".local/lib/tutor-live/current/scripts" / script
        return subprocess.run(
            [str(path), *args],
            env=env, capture_output=True, text=True, timeout=30, check=False,
        )  # fmt: skip

    def says(self, *args: str) -> str:
        return self.run("tutor_program.sh", *args).stdout.strip()

    def restarts(self) -> list[str]:
        log = self.home / "systemctl.log"
        return log.read_text().splitlines() if log.exists() else []


@pytest.fixture
def pc(tmp_path: Path) -> Pc:
    return Pc(tmp_path)


def test_the_dart_program_serves_and_does_the_commands(pc: Pc) -> None:
    assert pc.says(*SERVE) == "dart --port 8778"
    assert pc.says("review-due", "a b") == "dart review-due a b"


@pytest.mark.parametrize("command", ["peer", "teach", "redraft", "worker"])
def test_a_command_that_is_not_in_dart_runs_python(pc: Pc, command: str) -> None:
    # In the release: `-m tutor` takes the tutor of the folder that it is in.
    assert pc.says(command, "x") == f"python {pc.release} -m tutor {command} x"


def test_a_release_with_no_program_runs_python_and_says_so(pc: Pc) -> None:
    pc.program.unlink()
    done = pc.run("tutor_program.sh", *SERVE)
    assert done.stdout.startswith("python ")
    assert "running Python" in done.stderr


def test_the_way_back_and_forth(pc: Pc) -> None:
    assert pc.run("pc_side.sh", "status").stdout == "dart\n"
    assert pc.restarts() == []
    assert pc.run("pc_side.sh", "python").stdout == "python\n"
    assert pc.says(*SERVE) == f"python {pc.release} -m tutor --port 8778"
    assert pc.run("pc_side.sh", "python").returncode == 0
    assert pc.restarts() == ["--user try-restart tutor.service"]  # one change
    assert pc.run("pc_side.sh", "dart").stdout == "dart\n"
    assert pc.says(*SERVE) == "dart --port 8778"
    assert len(pc.restarts()) == 2


def test_python_stays_when_the_dart_program_does_not_start(pc: Pc) -> None:
    pc.run("pc_side.sh", "python")
    _stub(pc.program, "exit 1")
    assert pc.run("pc_side.sh", "dart").returncode == 1
    assert pc.side.exists()
    assert pc.run("pc_side.sh").returncode == 2


def test_the_units_start_this_program() -> None:
    start = "ExecStart=%h/.local/lib/tutor-live/current/scripts/tutor_program.sh "
    for unit in ("tutor.service", "tutor-draw.service"):
        assert start in (ROOT / "systemd" / unit).read_text(encoding="utf-8")
