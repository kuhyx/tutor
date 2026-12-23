# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A CLI that ends between two turns: the SDK's own subprocess, a scripted CLI."""

from __future__ import annotations

import asyncio
import json
import logging
import os
from pathlib import Path
import signal
import sys
import time
from typing import TYPE_CHECKING, Any

from claude_agent_sdk import ClaudeAgentOptions, CLIConnectionError
import pytest

from tutor import model_fault, revive
from tutor.session import TutorSession
from tutor.tests.test_model_fault import entries

if TYPE_CHECKING:
    from tutor.tests.conftest import FaultRig

# Speaks the CLI's stream-json: logs its pid and each prompt, answers "re: <n>".
# SIGTERM ends it with exit code 0, as pasta (the model sandbox) ends.
CLI = """#!{python}
import json, os, signal, sys

HERE = {here!r}

def log(name, value):
    with open(os.path.join(HERE, name), "a") as out:
        out.write(json.dumps(value) + "\\n")

def say(**message):
    print(json.dumps(message), flush=True)

if "-v" in sys.argv or "--version" in sys.argv:
    print("9.9.9 (Claude Code)")
    sys.exit(0)
if os.path.exists(os.path.join(HERE, "broken")):
    print("no more starts", file=sys.stderr, flush=True)
    sys.exit(3)
signal.signal(signal.SIGTERM, lambda *_: os._exit(0))
print("cli up", file=sys.stderr, flush=True)
log("pids", os.getpid())
turn = 0
for line in sys.stdin:
    message = json.loads(line)
    if message["type"] == "control_request":
        say(type="control_response", response=dict(
            subtype="success", request_id=message["request_id"], response=dict()))
    elif message["type"] == "user":
        turn += 1
        log("prompts", [os.getpid(), message["message"]["content"]])
        say(type="result", subtype="success", is_error=False, result=f"re: {{turn}}",
            session_id="s", duration_ms=1, duration_api_ms=1, num_turns=1,
            total_cost_usd=0.0)
"""


def rows(here: Path, name: str) -> list[Any]:
    """What the scripted CLI logged under ``name``."""
    path = here / name
    return [json.loads(line) for line in path.read_text().splitlines()]


@pytest.fixture
def opts(tmp_path: Path) -> ClaudeAgentOptions:
    """Options that run the scripted CLI."""
    cli = tmp_path / "fake_cli.py"
    cli.write_text(CLI.format(python=sys.executable, here=str(tmp_path)))
    cli.chmod(0o755)
    return ClaudeAgentOptions(cli_path=cli, cwd=tmp_path)


def await_gone(pid: int) -> None:
    """Block until ``pid`` was reaped, 10 s at most."""
    limit = time.monotonic() + 10
    while Path(f"/proc/{pid}").exists():
        assert time.monotonic() < limit, f"{pid} is still there"
        time.sleep(0.01)


async def end(pid: int, how: signal.Signals) -> None:
    """Kill ``pid`` and wait until the event loop has reaped it."""
    os.kill(pid, how)
    await asyncio.to_thread(await_gone, pid)
    await asyncio.sleep(0.05)  # the SDK's reader sees the end of the stream


@pytest.mark.parametrize(
    "killed", [(signal.SIGTERM, "0"), (signal.SIGKILL, "-9")], ids=["term", "kill"]
)
def test_a_cli_killed_between_turns_is_replaced_and_told_the_conversation(
    fault: FaultRig,
    opts: ClaudeAgentOptions,
    tmp_path: Path,
    caplog: pytest.LogCaptureFixture,
    killed: tuple[signal.Signals, str],
) -> None:
    how, code = killed

    async def go() -> list[str]:
        sess = TutorSession(opts, timeout=30)
        said = [(await sess.ask_raw("one")).text]
        await end(rows(tmp_path, "pids")[0], how)
        said += [(await sess.ask_raw("two")).text, (await sess.ask_raw("three")).text]
        assert sess.restarts == 0  # not amnesic: the engine must not re-prime it
        await sess.close()
        return said

    with caplog.at_level(logging.WARNING, logger="tutor.session"):
        assert asyncio.run(go()) == ["re: 1", "re: 1", "re: 2"]
    first, second = rows(tmp_path, "pids")
    (_, one), (by, two), (last, three) = rows(tmp_path, "prompts")
    assert (one, three) == ("one", "three")  # led once, not on every later turn
    assert first != second == by == last
    assert two.startswith(revive.HEAD)
    assert "SENT:\none\n\nYOU:\nre: 1" in two
    assert two.endswith("</transcript>\n\ntwo")
    assert f"terminated process (exit code: {code})" in caplog.text
    assert "stderr: cli up" in caplog.text
    assert entries(fault) == []  # the learner got the answer: no fault to file


def test_a_fresh_cli_that_fails_too_is_raised_logged_and_filed(
    fault: FaultRig,
    opts: ClaudeAgentOptions,
    tmp_path: Path,
    caplog: pytest.LogCaptureFixture,
) -> None:
    async def go() -> None:
        sess = TutorSession(opts, timeout=30)
        await sess.ask_raw("one")
        (tmp_path / "broken").touch()
        await end(rows(tmp_path, "pids")[0], signal.SIGKILL)
        with pytest.raises(Exception, match="exit code: 3"):
            await sess.ask_raw("two")
        assert sess.restarts == 1  # the next ask is re-primed by its caller
        await sess.close()

    with caplog.at_level(logging.WARNING, logger="tutor.session"):
        asyncio.run(go())
    assert len(rows(tmp_path, "prompts")) == 1  # one retry, not a loop
    assert "terminated process (exit code: -9)" in caplog.text
    assert "stderr: no more starts" in caplog.text
    assert [e["kind"] for e in entries(fault)] == [model_fault.ERROR_KIND]


def test_only_one_retry_when_the_fresh_cli_is_gone_as_well(
    fault: FaultRig, opts: ClaudeAgentOptions, monkeypatch: pytest.MonkeyPatch
) -> None:
    tries: list[object] = []

    async def gone(*args: object) -> None:
        tries.append(args)
        msg = f"Cannot write to terminated process (exit code: {len(tries)})"
        raise CLIConnectionError(msg)

    monkeypatch.setattr("tutor.session._once", gone)

    async def go() -> None:
        sess = TutorSession(opts, timeout=30)
        with pytest.raises(CLIConnectionError, match="exit code: 2"):
            await sess.ask_raw("one")
        await sess.close()

    asyncio.run(go())
    assert len(tries) == 2
    (entry,) = entries(fault)
    assert entry["error"].startswith("CLIConnectionError: Cannot write")


def test_memory_leads_blocks_and_skips_an_empty_conversation() -> None:
    memory = revive.Memory(lost=True)
    assert memory.lead("hi") == "hi"  # nothing was said yet
    image = {"type": "image", "source": {}}
    memory.answered([{"type": "text", "text": "look"}, image], "seen")
    assert memory.lead([image]) == [image]
    memory.lost = True
    led = memory.lead([image])
    assert isinstance(led, list)
    recap, kept = led
    assert f"look\n\n{revive.IMAGE_NOTE}\n\nYOU:\nseen" in recap["text"]
    assert kept is image


def test_the_stderr_tail_is_short_and_empties_when_taken() -> None:
    seen: list[str] = []
    tail = revive.StderrTail(seen.append)
    for n in range(30):
        tail(f"{n}\n")
    assert len(seen) == 30
    assert tail.take().split("\n") == [str(n) for n in range(10, 30)]
    assert tail.take() == "(none)"
