from __future__ import annotations

import contextlib
from dataclasses import dataclass
import functools
import logging
import math
import os
from pathlib import Path
import shutil
import signal
import subprocess
import tempfile
import time
from typing import IO, TYPE_CHECKING

from code_runner._model import MAX_CAPTURE, Limits, RunnerError

if TYPE_CHECKING:
    from collections.abc import Iterator

_logger = logging.getLogger(__name__)

WORK = "/work"
PRLIMIT = "/usr/bin/prlimit"
_ROOT_LINKS = ("bin", "sbin", "lib", "lib64")
_REMOVE_TRIES = 40
_REMOVE_PAUSE_S = 0.05


@dataclass(frozen=True)
class BoxResult:
    returncode: int
    timed_out: bool
    stdout: str
    stderr: str
    elapsed_ms: float


def _root_links() -> list[str]:
    args: list[str] = []
    for name in _ROOT_LINKS:
        path = Path("/") / name
        if path.is_symlink():
            args += ["--symlink", str(path.readlink()), str(path)]
        elif path.is_dir():
            args += ["--ro-bind", str(path), str(path)]
    return args


def _base_argv() -> list[str]:
    return [
        "bwrap",
        "--unshare-all",  # no --share-net: no network at all, loopback included
        "--die-with-parent",
        "--new-session",
        "--clearenv",
        "--ro-bind",
        "/usr",
        "/usr",
        *_root_links(),
        "--proc",
        "/proc",
        "--dev",
        "/dev",
        "--tmpfs",
        "/tmp",
    ]


def bwrap_argv(
    command: list[str],
    scratch: Path,
    limits: Limits,
    memory_bytes: int,
    ro_binds: tuple[str, ...] = (),
) -> list[str]:
    argv = _base_argv()
    for bind in ro_binds:
        argv += ["--ro-bind", bind, bind]
    argv += ["--bind", str(scratch), WORK, "--remount-ro", "/", "--chdir", WORK]
    for name, value in (
        ("HOME", WORK),
        ("PATH", "/usr/bin"),
        ("LANG", "C.UTF-8"),
        ("PYTHONIOENCODING", "utf-8"),
    ):
        argv += ["--setenv", name, value]
    cpu = math.ceil(limits.timeout_s) + 1
    return [
        *argv,
        "--",
        PRLIMIT,
        f"--as={memory_bytes}",
        f"--nproc={limits.nproc}",
        f"--fsize={limits.fsize_bytes}",
        f"--nofile={limits.nofile}",
        f"--cpu={cpu}",
        "--core=0",
        "--",
        *command,
    ]


@functools.cache
def check_sandbox() -> None:
    if not Path(PRLIMIT).is_file():
        msg = f"{PRLIMIT} is missing (util-linux)"
        raise RunnerError(msg)
    try:
        probe = subprocess.run(
            [*_base_argv(), "/usr/bin/true"],
            capture_output=True,
            check=False,
            timeout=20,
        )
    except OSError as exc:
        msg = f"bubblewrap (bwrap) cannot start: {exc}"
        raise RunnerError(msg) from exc
    if probe.returncode != 0:
        detail = probe.stderr.decode(errors="replace").strip()
        msg = f"bubblewrap cannot create the sandbox: {detail}"
        raise RunnerError(msg)


def _read(handle: IO[bytes]) -> str:
    handle.seek(0)
    return handle.read(MAX_CAPTURE).decode("utf-8", errors="replace")


def execute(
    command: list[str],
    scratch: Path,
    limits: Limits,
    memory_bytes: int,
    ro_binds: tuple[str, ...] = (),
) -> BoxResult:
    check_sandbox()
    argv = bwrap_argv(command, scratch, limits, memory_bytes, ro_binds)
    with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
        started = time.monotonic()
        with subprocess.Popen(
            argv,
            stdin=subprocess.DEVNULL,
            stdout=out,
            stderr=err,
            env={"PATH": "/usr/bin:/bin"},
            start_new_session=True,
        ) as proc:
            timed_out = False
            try:
                proc.wait(timeout=limits.timeout_s)
            except subprocess.TimeoutExpired:
                timed_out = True
                os.killpg(proc.pid, signal.SIGKILL)
        elapsed = (time.monotonic() - started) * 1000
        return BoxResult(proc.returncode, timed_out, _read(out), _read(err), elapsed)


def _remove(path: Path) -> None:
    """Delete ``path``; a sandbox just killed (a fork bomb) may still be exiting.

    Its last processes can add or hold files for a few ms, so the first
    ``rmtree`` may find the directory not empty: try again for about 2 s.
    """
    for _ in range(_REMOVE_TRIES):
        try:
            shutil.rmtree(path)
        except FileNotFoundError:
            return
        except OSError as exc:
            _logger.warning("scratch %s not removable yet: %s", path, exc)
            time.sleep(_REMOVE_PAUSE_S)
        else:
            return
    shutil.rmtree(path)


@contextlib.contextmanager
def scratch_dir() -> Iterator[Path]:
    """A private scratch directory, removed even when the sandbox dies slowly."""
    path = Path(tempfile.mkdtemp(prefix="code-runner-"))
    try:
        yield path
    finally:
        _remove(path)
