"""``run_script``: a lab runs whole, sees system packages, and stays boxed."""

from __future__ import annotations

import subprocess
from typing import TYPE_CHECKING

import pytest

from code_runner import Limits, run_script
from code_runner._sandbox import WORK, BoxResult
from code_runner.tests.conftest import needs_sandbox

if TYPE_CHECKING:
    from pathlib import Path


def test_the_script_is_written_and_run_by_python_in_the_box() -> None:
    seen: dict[str, object] = {}

    def box(
        command: list[str],
        scratch: Path,
        limits: Limits,
        memory: int,
        binds: tuple[str, ...],
    ) -> BoxResult:
        seen.update(
            command=command, text=(scratch / "lab.py").read_text(), memory=memory
        )
        seen.update(limits=limits, binds=binds)
        return BoxResult(
            3, timed_out=False, stdout="out", stderr="err", elapsed_ms=12.5
        )

    done = run_script("print(1)\n", box=box)
    assert seen["text"] == "print(1)\n"
    command = seen["command"]
    assert isinstance(command, list)
    assert command[-1] == f"{WORK}/lab.py"
    assert "-I" in command
    assert seen["memory"] == 1024 * 1024 * 1024
    assert seen["limits"] == Limits(timeout_s=30.0)
    assert (done.returncode, done.timed_out, done.stdout, done.stderr, done.ms) == (
        3,
        False,
        "out",
        "err",
        12.5,
    )


@needs_sandbox
def test_a_numpy_lab_runs_and_prints() -> None:
    probe = ["/usr/bin/python3", "-c", "import numpy"]
    if subprocess.run(probe, capture_output=True, check=False).returncode:
        pytest.skip("the system python has no numpy")
    done = run_script("import numpy as np\nprint(int(np.arange(5).sum()))\n")
    assert (done.returncode, done.stdout.strip()) == (0, "10")


@needs_sandbox
def test_a_lab_has_no_network() -> None:
    code = (
        "import socket\n"
        "try:\n"
        "    socket.create_connection(('1.1.1.1', 53), timeout=1)\n"
        "    print('open')\n"
        "except OSError:\n"
        "    print('blocked')\n"
    )
    assert run_script(code).stdout.strip() == "blocked"


@needs_sandbox
def test_a_lab_that_runs_too_long_is_killed() -> None:
    done = run_script("while True:\n    pass\n", limits=Limits(timeout_s=1.0))
    assert done.timed_out


@needs_sandbox
def test_an_exception_reaches_stderr() -> None:
    done = run_script("raise SystemExit('boom')\n")
    assert done.returncode == 1
    assert "boom" in done.stderr
