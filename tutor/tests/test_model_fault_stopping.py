# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A model CLI that the PC's shutdown kills is not a fault of the tutor."""

from __future__ import annotations

import asyncio
import subprocess
from typing import TYPE_CHECKING

from claude_agent_sdk import ClaudeAgentOptions, CLIConnectionError, ProcessError
import pytest

from tutor import model_fault
from tutor.session import TutorSession
from tutor.tests.test_model_fault import entries

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.tests.conftest import FaultRig


def _systemctl(tmp_path: Path, body: str) -> str:
    """A fake ``systemctl`` that runs ``body``."""
    path = tmp_path / "systemctl"
    path.write_text(f"#!/bin/sh\n{body}\n")
    path.chmod(0o755)
    return str(path)


@pytest.mark.parametrize("state", ["stopping", "running"])
def test_a_cli_killed_by_sigterm_is_filed_only_while_the_pc_stays_on(
    state: str, fault: FaultRig, tmp_path: Path
) -> None:
    """The restart of 2026-12-27: SIGTERM ended the CLI and it was filed."""
    ctl = _systemctl(tmp_path, f'[ "$1" = is-system-running ] && echo {state}; exit 1')
    fault.monitor.stopping = lambda: model_fault.pc_stopping(which=lambda _: ctl)
    cli = tmp_path / "fake_cli.sh"
    cli.write_text("#!/bin/sh\nread -r _\nkill -TERM $$\n")
    cli.chmod(0o755)

    async def go() -> None:
        sess = TutorSession(ClaudeAgentOptions(cli_path=cli, cwd=tmp_path))
        with pytest.raises((ProcessError, CLIConnectionError)):
            await asyncio.wait_for(sess.ask_raw("hi"), 20)
        await sess.close()

    asyncio.run(go())
    kinds = [e["kind"] for e in entries(fault)]
    assert kinds == ([] if state == "stopping" else [model_fault.ERROR_KIND])


def test_no_answer_from_systemd_means_not_stopping(tmp_path: Path) -> None:
    assert not model_fault.pc_stopping(which=lambda _: None)
    gone = str(tmp_path / "gone")
    assert not model_fault.pc_stopping(which=lambda _: gone)

    def slow(argv: list[str], **_: object) -> None:
        raise subprocess.TimeoutExpired(argv, 2)

    assert not model_fault.pc_stopping(run=slow, which=lambda _: gone)
