# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A warm Lean REPL: Mathlib is loaded once, then each card's proof is checked.

``lean_check`` compiles a card through here when the REPL is built
(leanprover-community/repl at the project's Lean version, in
``~/.cache/tutor/lean/repl``; ``TUTOR_LEAN_REPL`` names another binary).
One process serves every card, one card at a time (a lock), so twelve
cards checked side by side never load Mathlib twelve times (about 4 GB
each). A check takes milliseconds once ``import Mathlib`` has run.

The process ends after :data:`IDLE_S` without a check and after
:data:`MAX_CMDS` checks (each check keeps its environment in memory).
A REPL that dies or answers garbage raises :class:`CrashedError`, and the
caller compiles that card the cold way; a check over its time limit kills
the process and raises ``TimeoutError``.
"""

from __future__ import annotations

import atexit
import contextlib
import json
import os
from pathlib import Path
import queue
import signal
import subprocess
import threading
from typing import Any, Final

REPL: Final = Path(
    os.environ.get(
        "TUTOR_LEAN_REPL",
        Path.home() / ".cache/tutor/lean/repl/.lake/build/bin/repl",
    )
)
IDLE_S: Final = 600
MAX_CMDS: Final = 400


class CrashedError(Exception):
    """The REPL died or answered something that is not its JSON."""


def ready() -> bool:
    """Whether the REPL binary is built."""
    return REPL.exists()


class _Repl:
    """One REPL process with Mathlib imported (environment :attr:`env`)."""

    def __init__(self, lake: str, project: Path, timeout: float) -> None:
        self.proc = subprocess.Popen(
            [lake, "env", str(REPL)],
            cwd=project,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            start_new_session=True,  # a kill takes lake and the REPL together
        )
        self.answers: queue.Queue[str | None] = queue.Queue()
        self.reader = threading.Thread(target=self._read, daemon=True)
        self.reader.start()
        self.cmds = 0
        head = self.ask({"cmd": "import Mathlib"}, timeout)
        if not isinstance(head.get("env"), int) or head.get("messages"):
            self.close()
            msg = f"import Mathlib failed in the REPL: {head}"
            raise CrashedError(msg)
        self.env: int = head["env"]

    def _read(self) -> None:
        """Each answer (a JSON object ended by a blank line) to the queue."""
        if self.proc.stdout is None:  # Popen was given PIPE
            return
        lines: list[str] = []
        for line in self.proc.stdout:
            if line.strip():
                lines.append(line)
            elif lines:
                self.answers.put("".join(lines))
                lines = []
        if lines:
            self.answers.put("".join(lines))
        self.answers.put(None)  # the process ended

    def ask(self, cmd: dict[str, Any], timeout: float) -> dict[str, Any]:
        """The REPL's answer to ``cmd``."""
        if self.proc.stdin is None:
            msg = "the Lean REPL has no stdin"
            raise CrashedError(msg)
        try:
            self.proc.stdin.write(json.dumps(cmd) + "\n\n")
            self.proc.stdin.flush()
        except OSError as err:
            raise CrashedError(str(err)) from err
        try:
            raw = self.answers.get(timeout=timeout)
        except queue.Empty:
            self.close()
            msg = f"the Lean REPL took over {timeout:.0f} s"
            raise TimeoutError(msg) from None
        if raw is None:
            msg = f"the Lean REPL exited ({self.proc.poll()})"
            raise CrashedError(msg)
        try:
            got = json.loads(raw)
        except ValueError as err:
            raise CrashedError(raw[:200]) from err
        if not isinstance(got, dict):
            raise CrashedError(raw[:200])
        return got

    def close(self) -> None:
        with contextlib.suppress(OSError):
            os.killpg(self.proc.pid, signal.SIGKILL)
        with contextlib.suppress(subprocess.TimeoutExpired):
            self.proc.wait(timeout=10)
        self.reader.join(timeout=5)  # it ends at the closed pipe's EOF
        for pipe in (self.proc.stdin, self.proc.stdout):
            with contextlib.suppress(OSError):
                if pipe is not None:
                    pipe.close()


_lock = threading.Lock()
_live: list[_Repl] = []  # the running REPL, if any
_timer: list[threading.Timer] = []


def _shut() -> None:
    """End the running REPL (call with :data:`_lock` held)."""
    while _live:
        _live.pop().close()


def _idle() -> None:
    with _lock:
        _shut()


def stop() -> None:
    """End the REPL now (tests, interpreter exit)."""
    with _lock:
        while _timer:
            _timer.pop().cancel()
        _shut()


atexit.register(stop)


def run(body: str, lake: str, project: Path, timeout: float) -> list[dict[str, Any]]:
    """Lean's messages on ``body`` (no ``import`` lines) after ``import Mathlib``.

    Each message: ``severity``, ``pos`` (``line`` from 1 in ``body``,
    ``column``) and ``data``. Raises :class:`CrashedError` or ``TimeoutError``.
    """
    with _lock:
        while _timer:
            _timer.pop().cancel()
        try:
            if _live and _live[0].cmds >= MAX_CMDS:
                _shut()
            if not _live:
                _live.append(_Repl(lake, project, timeout))
            repl = _live[0]
            repl.cmds += 1
            got = repl.ask({"cmd": body, "env": repl.env}, timeout)
        except CrashedError, TimeoutError:
            _shut()
            raise
        finally:
            timer = threading.Timer(IDLE_S, _idle)
            timer.daemon = True
            timer.start()
            _timer.append(timer)
    messages = got.get("messages")
    found = (
        [m for m in messages if isinstance(m, dict)]
        if isinstance(messages, list)
        else []
    )
    if got.get("sorries") and not any("sorry" in str(m.get("data")) for m in found):
        found.append(
            {
                "severity": "warning",
                "pos": {"line": 1, "column": 0},
                "data": "declaration uses `sorry`",
            }
        )
    return found
