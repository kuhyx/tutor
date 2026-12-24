# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Starting, watching and stopping leetcode-guard's screen program."""

from __future__ import annotations

import subprocess
from typing import TYPE_CHECKING, Any
from unittest.mock import MagicMock

import pytest

from tutor import gate_hold

if TYPE_CHECKING:
    from collections.abc import Callable
    from pathlib import Path


class _Clock:
    """``root.after`` by hand."""

    def __init__(self) -> None:
        self.due: list[Callable[[], None]] = []

    def after(self, _ms: int, call: Callable[[], None]) -> None:
        self.due.append(call)

    def tick(self) -> None:
        due, self.due = self.due, []
        for call in due:
            call()


@pytest.fixture
def program(tmp_path: Path) -> Path:
    path = tmp_path / "exercise_hold"
    path.touch()
    return path


@pytest.fixture
def ran(monkeypatch: pytest.MonkeyPatch) -> list[tuple[str, ...]]:
    """Every short command; each exits 0."""
    commands: list[tuple[str, ...]] = []

    def run(command: tuple[str, ...], **_kw: Any) -> MagicMock:
        commands.append(command)
        return MagicMock(returncode=0)

    monkeypatch.setattr(subprocess, "run", run)
    return commands


@pytest.fixture
def process(monkeypatch: pytest.MonkeyPatch) -> MagicMock:
    """The program, running until ``poll`` says otherwise."""
    popen = MagicMock()
    popen.return_value.poll.return_value = None
    monkeypatch.setattr(subprocess, "Popen", popen)
    popen.return_value.popen = popen
    running: MagicMock = popen.return_value
    return running


def test_ready_asks_the_program(program: Path, ran: list[tuple[str, ...]]) -> None:
    assert gate_hold.TutorHold(program).ready()
    assert ran == [(str(program), "--check")]


def test_not_ready_without_the_program(tmp_path: Path) -> None:
    assert not gate_hold.TutorHold(tmp_path / "none").ready()


def test_not_ready_when_i3_does_not_answer(
    program: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    hung = MagicMock(side_effect=subprocess.TimeoutExpired("x", 2))
    monkeypatch.setattr(subprocess, "run", hung)
    assert not gate_hold.TutorHold(program).ready()


def test_nothing_is_held_before_the_start(program: Path) -> None:
    assert not gate_hold.TutorHold(program).active


def test_start_holds_the_tutor_of_its_own_display(
    program: Path, process: MagicMock, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("I3SOCK", "/the/real/desktop")
    hold = gate_hold.TutorHold(program)
    assert hold.start(_Clock().after, MagicMock())
    assert hold.active
    assert process.popen.call_args.args == ([str(program), "--tutor", "/"],)
    assert "I3SOCK" not in process.popen.call_args.kwargs["env"]


def test_stop_closes_the_pipe_and_is_no_loss(program: Path, process: MagicMock) -> None:
    clock, lost = _Clock(), MagicMock()
    hold = gate_hold.TutorHold(program)
    hold.start(clock.after, lost)
    clock.tick()
    hold.stop()
    hold.stop()
    process.stdin.close.assert_called_once()
    process.terminate.assert_called_once()
    process.poll.return_value = 0
    clock.tick()
    lost.assert_not_called()
    assert not clock.due


def test_stop_without_a_pipe_still_ends_it(program: Path, process: MagicMock) -> None:
    process.stdin = None
    hold = gate_hold.TutorHold(program)
    hold.start(_Clock().after, MagicMock())
    hold.stop()
    process.terminate.assert_called_once()


def test_a_hold_that_ends_by_itself_is_reported_once_and_not_tried_again(
    program: Path, process: MagicMock, ran: list[tuple[str, ...]]
) -> None:
    clock, lost = _Clock(), MagicMock()
    hold = gate_hold.TutorHold(program)
    hold.start(clock.after, lost)
    clock.tick()
    process.poll.return_value = 4
    clock.tick()
    lost.assert_called_once()
    assert ran == [("i3-msg", 'mode "default"')]
    assert not hold.active
    assert not hold.ready()
    assert not clock.due


def test_a_program_that_does_not_start(
    program: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(subprocess, "Popen", MagicMock(side_effect=OSError))
    hold = gate_hold.TutorHold(program)
    assert not hold.start(_Clock().after, MagicMock())
    assert not hold.ready()
