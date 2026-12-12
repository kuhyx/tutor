from __future__ import annotations

import contextlib
from dataclasses import dataclass
import functools
import json
import logging
import math
import os
from pathlib import Path
import select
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
# Longest wait for a killed sandbox's last process to go after a timeout.
_DRAIN_S = 5.0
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


def _sandbox_init(info: int) -> int | None:
    """The host pid of the sandbox's pid 1, from bwrap's ``--info-fd`` JSON."""
    os.set_blocking(info, False)
    try:
        payload = json.loads(os.read(info, 4096))
    except BlockingIOError, ValueError:  # nothing written yet, or a torn write
        return None
    pid = payload.get("child-pid") if isinstance(payload, dict) else None
    return pid if isinstance(pid, int) and not isinstance(pid, bool) else None


def _kill_box(leader: int, info: int) -> None:
    """SIGKILL bwrap and its pid namespace; return once that namespace is empty.

    Killing bwrap alone left the sandbox's processes to die a moment later
    (``--die-with-parent`` is asynchronous): under load a fork bomb's children
    kept writing ``.result-*`` files into the scratch dir while the caller
    removed it (``OSError: Directory not empty``). The namespace's pid 1 only
    reports its exit once the kernel has reaped every process in it.
    """
    init = _sandbox_init(info)
    pidfd = None
    if init is not None:
        try:  # opened while bwrap lives, so the pid is still the sandbox's
            pidfd = os.pidfd_open(init)
        except ProcessLookupError:
            pidfd = None
    os.killpg(leader, signal.SIGKILL)
    if pidfd is None:
        return
    try:
        with contextlib.suppress(ProcessLookupError):  # it is gone already
            signal.pidfd_send_signal(pidfd, signal.SIGKILL)
            select.select([pidfd], [], [], _DRAIN_S)
    finally:
        os.close(pidfd)


def execute(
    command: list[str],
    scratch: Path,
    limits: Limits,
    memory_bytes: int,
    ro_binds: tuple[str, ...] = (),
) -> BoxResult:
    check_sandbox()
    argv = bwrap_argv(command, scratch, limits, memory_bytes, ro_binds)
    info_r, info_w = os.pipe()
    argv[1:1] = ["--info-fd", str(info_w)]
    try:
        with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
            started = time.monotonic()
            try:
                proc = subprocess.Popen(
                    argv,
                    stdin=subprocess.DEVNULL,
                    stdout=out,
                    stderr=err,
                    env={"PATH": "/usr/bin:/bin"},
                    start_new_session=True,
                    pass_fds=(info_w,),
                )
            finally:
                os.close(info_w)  # bwrap holds its own copy
            with proc:
                timed_out = False
                try:
                    proc.wait(timeout=limits.timeout_s)
                except subprocess.TimeoutExpired:
                    timed_out = True
                    _kill_box(proc.pid, info_r)
            elapsed = (time.monotonic() - started) * 1000
            return BoxResult(
                proc.returncode, timed_out, _read(out), _read(err), elapsed
            )
    finally:
        os.close(info_r)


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
