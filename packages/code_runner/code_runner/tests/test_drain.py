"""A timed-out sandbox is empty before the scratch dir it wrote to is removed.

Killing bwrap alone left a fork bomb's children alive for a moment; under load
they kept writing ``.result-*`` files into the scratch dir while
``TemporaryDirectory`` removed it, and ``run`` raised ``OSError: Directory not
empty: /var/disktmp/code-runner-*`` (2026-12-07, the fork-bomb isolation test).
"""

from __future__ import annotations

import json
import os
import subprocess

from code_runner import Example, Limits, run
from code_runner._sandbox import _kill_box, _sandbox_init

WRITERS = (
    "import os\n"
    "def f(a):\n"
    "    for _ in range(6):\n"
    "        if os.fork() == 0:\n"
    "            break\n"
    "    n = 0\n"
    "    while True:\n"
    "        n += 1\n"
    "        open(f'/work/junk-{os.getpid()}-{n % 50}', 'w').close()\n"
)


def test_writers_still_alive_at_the_timeout_do_not_break_the_cleanup() -> None:
    """The old code failed about one run in seven here; it raised, not erred."""
    for _ in range(4):
        [result] = run(
            "python3",
            WRITERS,
            "def f(a):\n",
            [Example(1, {"a": 0}, 1)],
            limits=Limits(timeout_s=1.0),
        )
        assert result.error == "TimeLimitExceeded"


def _info(payload: bytes | None) -> int:
    """A read end holding what bwrap's ``--info-fd`` would (None: nothing)."""
    read, write = os.pipe()
    if payload is not None:
        os.write(write, payload)
    os.close(write)
    return read


def _init_of(payload: bytes | None) -> int | None:
    read = _info(payload)
    try:
        return _sandbox_init(read)
    finally:
        os.close(read)


def test_the_sandbox_init_comes_from_the_info_json_only() -> None:
    assert _init_of(b'{\n    "child-pid": 4242,\n    "pid-namespace": 1\n}\n') == 4242
    assert _init_of(None) is None
    assert _init_of(b'{"child-pid": 4') is None
    assert _init_of(b"[4242]") is None
    assert _init_of(b'{"child-pid": "4242"}') is None
    assert _init_of(b'{"child-pid": true}') is None


def test_nothing_written_yet_reads_as_no_init() -> None:
    read, write = os.pipe()
    try:
        assert _sandbox_init(read) is None
    finally:
        os.close(read)
        os.close(write)


def _sleeper() -> subprocess.Popen[bytes]:
    return subprocess.Popen(["/usr/bin/sleep", "97"], start_new_session=True)


def test_kill_box_kills_the_group_and_waits_for_the_init() -> None:
    proc = _sleeper()
    read = _info(json.dumps({"child-pid": proc.pid}).encode())
    try:
        _kill_box(proc.pid, read)
    finally:
        os.close(read)
    assert proc.wait(timeout=5) == -9


def test_kill_box_without_an_init_still_kills_bwrap() -> None:
    proc = _sleeper()
    read = _info(None)
    try:
        _kill_box(proc.pid, read)
    finally:
        os.close(read)
    assert proc.wait(timeout=5) == -9


def test_kill_box_with_an_init_gone_already_still_kills_bwrap() -> None:
    gone = subprocess.Popen(["/usr/bin/true"])
    gone.wait()
    proc = _sleeper()
    read = _info(json.dumps({"child-pid": gone.pid}).encode())
    try:
        _kill_box(proc.pid, read)
    finally:
        os.close(read)
    assert proc.wait(timeout=5) == -9


def test_kill_box_with_an_init_that_has_exited_returns_at_once() -> None:
    """An exited (zombie) pid 1 still opens, and its pidfd reads at once."""
    proc = _sleeper()
    zombie = subprocess.Popen(["/usr/bin/true"])
    read = _info(json.dumps({"child-pid": zombie.pid}).encode())
    os.waitid(os.P_PID, zombie.pid, os.WEXITED | os.WNOWAIT)  # exited, not reaped
    try:
        _kill_box(proc.pid, read)
    finally:
        os.close(read)
        zombie.wait()
    assert proc.wait(timeout=5) == -9
