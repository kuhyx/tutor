# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The /leetcode coach's rules: ``leetcode-coach call <name>`` as a function.

The coach is one Dart program of leetcode-guard; its deploy puts the command
under ``~/.local/bin``. Both sides write one JSON object per line: this side
the arguments, the program its ``result`` or ``error``. Before that it may
write an ``ask``, which this side answers with its own model.
"""

from __future__ import annotations

import contextlib
import json
import logging
import os
from pathlib import Path
import subprocess
import threading
from typing import IO, TYPE_CHECKING, Any, Final, cast

from tutor.relay.errors import RequestError

if TYPE_CHECKING:
    from collections.abc import Callable

type Json = Any
type Ask = Callable[[str, str, dict[str, Any]], dict[str, Any]]

_logger = logging.getLogger(__name__)
COMMAND: Final = ".local/bin/leetcode-coach"  # under HOME
KINDS: Final[dict[str, type[Exception]]] = {
    "lookup": LookupError,
    "os": OSError,
    "value": ValueError,
}
# How long the program may be silent. ``check`` asks the free models for up to
# 200 s when this side's model has no answer; ``cards`` talks to Anki.
SILENT_S: Final = 60.0
SLOW: Final = {"check": 220.0, "cards": 120.0, "log": 5.0}


def command() -> Path:
    """The coach's command, or ``worker_error`` when it is not installed."""
    path = Path.home() / COMMAND
    if not os.access(path, os.X_OK):
        msg = "leetcode-coach is not installed on the worker"
        raise RequestError(msg, code="worker_error")
    return path


def _no_model(system: str, prompt: str, schema: dict[str, Any]) -> dict[str, Any]:
    del system, prompt, schema
    msg = "this call has no model to ask"
    raise RuntimeError(msg)


def _answer(ask: Ask, question: dict[str, Any]) -> dict[str, Any]:
    try:
        got = ask(question["system"], question["prompt"], question["schema"])
    except Exception as err:  # pylint: disable=broad-exception-caught
        _logger.exception("the coach's question has no answer")
        return {"error": repr(err)}
    return {"answer": got}


def _send(stdin: IO[str], line: dict[str, Any]) -> None:
    try:
        stdin.write(json.dumps(line) + "\n")
        stdin.flush()
    except BrokenPipeError:
        # The program has ended; what it wrote, or its exit code, says why.
        _logger.warning("leetcode-coach stopped reading")
        with contextlib.suppress(BrokenPipeError):
            stdin.close()


def _receive(run: subprocess.Popen[str], name: str) -> dict[str, Any]:
    limit, late = SLOW.get(name, SILENT_S), threading.Event()

    def stop() -> None:
        late.set()
        run.kill()

    timer = threading.Timer(limit, stop)
    timer.start()
    try:
        raw = cast("IO[str]", run.stdout).readline()
    finally:
        timer.cancel()
    if raw:
        return cast("dict[str, Any]", json.loads(raw))
    if late.is_set():
        msg = f"leetcode-coach {name} gave no answer in {limit:.0f} s"
        raise TimeoutError(msg)
    msg = f"leetcode-coach {name} ended without an answer (exit {run.wait()})"
    raise RuntimeError(msg)


def call(name: str, args: dict[str, Any] | None = None, ask: Ask = _no_model) -> Json:
    """What the coach's rule ``name`` gives for ``args``; blocks.

    Raises ``LookupError``, ``OSError`` (``TimeoutError`` too), ``ValueError``
    or ``RuntimeError``, as the program says. Whatever ``ask`` raises is told
    to the program, which then asks the free models.
    """
    line = [str(command()), "call", name]
    with subprocess.Popen(
        line, stdin=subprocess.PIPE, stdout=subprocess.PIPE, encoding="utf-8"
    ) as run:
        stdin = cast("IO[str]", run.stdin)
        _send(stdin, args or {})
        while "ask" in (got := _receive(run, name)):
            _send(stdin, _answer(ask, got["ask"]))
    if error := got.get("error"):
        raise KINDS.get(error["kind"], RuntimeError)(error["message"])
    return got["result"]
