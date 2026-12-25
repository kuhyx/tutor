# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A stand-in for the ``leetcode-coach`` program in the test's own HOME."""

from __future__ import annotations

import json
from pathlib import Path
import sys
from typing import Any

from tutor import coach_program

_PROGRAM = f"""#!{sys.executable} -IS
import json, pathlib, sys, time

here = pathlib.Path(__file__)
name = sys.argv[2]
heard = [sys.argv[1:], json.loads(sys.stdin.readline())]
for line in json.loads(here.with_name("lines.json").read_text())[name]:
    if line == "wait":
        time.sleep(60)
    elif line == "die":
        sys.exit(3)
    print(json.dumps(line), flush=True)
    if "ask" in line:
        heard.append(json.loads(sys.stdin.readline()))
with here.with_name("heard.jsonl").open("a") as log:
    log.write(json.dumps(heard) + chr(10))
"""


def install(lines: dict[str, list[Any]]) -> None:
    """Install a program that writes ``lines[name]`` for the call ``name``.

    The line ``"wait"`` is a minute of silence, ``"die"`` an exit with 3.
    """
    path = Path.home() / coach_program.COMMAND
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(_PROGRAM, encoding="utf-8")
    path.chmod(0o755)
    path.with_name("lines.json").write_text(json.dumps(lines), encoding="utf-8")


def heard() -> list[Any]:
    """Per finished call: its command line, its arguments, then each answer."""
    path = (Path.home() / coach_program.COMMAND).with_name("heard.jsonl")
    return [json.loads(row) for row in path.read_text(encoding="utf-8").splitlines()]
