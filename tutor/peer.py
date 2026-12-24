# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``python -m tutor peer``: the tutor of kuhy's other PC, open on this one.

kuhy, 2026-12-24: the LeetCode lock of the laptop asked for a tutor module and
could not open it, because the main PC ran the tutor. Two PCs must never run it
at once (one relay account), so ``tutor-peer.service`` brings the port of the
other one here through ssh. The page has the same address on both PCs, so
``run.sh`` and the browser profile with the sign-in work as they are. Its files
come from a copy on this PC (:mod:`tutor.peer_pages`), the rest from the other.

While the tunnel is up, the signed rows of the other PC are taken in
(:mod:`tutor.signed_state`): the locks here see the lesson end. Every few
seconds while the tutor's window is open, every few minutes else, and an
unchanged state costs one short answer (the laptop may pay for its data).

``~/.config/failover/peer`` names the other PC as ssh knows it.
"""

from __future__ import annotations

from datetime import UTC, datetime, timedelta
import logging
import os
from pathlib import Path
import subprocess
import time
from typing import TYPE_CHECKING, Final

import httpx

from tutor import peer_pages, signed_state
from tutor.ledger_io import LedgerError
from tutor.local_guard import LocalGuard

if TYPE_CHECKING:
    from collections.abc import Callable

PORT: Final = 8778
TICK_S: Final = 5.0
IDLE_S: Final = 300.0
TIMEOUT_S: Final = 60.0
# After one whole ledger, the days a late row may still belong to.
RECENT: Final = timedelta(days=7)
_logger = logging.getLogger(__name__)


def peer_file() -> Path:
    """The file with the ssh name of the other PC."""
    return Path.home() / ".config" / "failover" / "peer"


def link() -> Path:
    """The socket here that is the other PC's tutor port: no web page reaches it."""
    runtime = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    return Path(runtime, "tutor-peer.sock")


def ssh_line(*more: str) -> list[str]:
    """An ssh that never asks, and ends when the other PC is gone."""
    options = (
        "BatchMode=yes",
        "ServerAliveInterval=15",
        "ServerAliveCountMax=3",
        "ControlPath=none",
        *more,
    )
    return ["ssh", *(part for option in options for part in ("-o", option))]


def command(host: str) -> list[str]:
    """The ssh that serves ``host``'s tutor port at :func:`link`, or ends."""
    start = ssh_line("ExitOnForwardFailure=yes", "StreamLocalBindUnlink=yes")
    # -C: the answers are text, over a phone's hotspot.
    return [*start, "-N", "-C", "-L", f"{link()}:127.0.0.1:{PORT}", host]


def window_open() -> bool:
    """Whether the tutor's window is open here: its profile names a live browser."""
    default = Path.home() / ".local/share/tutor-desktop/profile"
    profile = Path(os.environ.get("TUTOR_DESKTOP_PROFILE") or default)
    holder = (profile / "SingletonLock").resolve()  # a link to <host>-<pid>
    return Path("/proc", holder.name.rpartition("-")[2]).exists()


class Mirror:
    """Takes the other PC's signed state in, when it is time to ask."""

    def __init__(
        self,
        client: httpx.Client,
        *,
        busy: Callable[[], bool] = window_open,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        """Ask through ``client``; ``busy`` says the window is open."""
        self._client = client
        self._busy = busy
        self._clock = clock
        self._asked: float | None = None
        self._tag = ""
        self._since = ""
        self._problem = ""

    def tick(self) -> None:
        """Ask if it is time. A failure is logged once and asked again next time."""
        now = self._clock()
        if self._asked is not None and now - self._asked < IDLE_S and not self._busy():
            return
        try:
            self._pull()
        except (httpx.HTTPError, OSError, ValueError, LedgerError) as exc:
            problem = f"{type(exc).__name__}: {exc}"
            if problem != self._problem:
                _logger.warning("the other PC's state was not taken in: %s", problem)
            self._problem, self._asked = problem, None
            return
        self._problem, self._asked = "", now

    def _pull(self) -> None:
        answer = self._client.get(
            signed_state.PATH,
            params={"since": self._since},
            headers={"If-None-Match": self._tag},
        )
        if answer.status_code == httpx.codes.NOT_MODIFIED:
            return
        answer.raise_for_status()
        if signed_state.absorb(answer.json()):
            _logger.info("took the other PC's state in")
        self._tag = answer.headers.get("etag", "")
        self._since = (datetime.now(tz=UTC) - RECENT).date().isoformat()


def follow(ssh: subprocess.Popen[bytes], *ticks: Callable[[], None]) -> int:
    """Do ``ticks`` until ``ssh`` ends; its exit status."""
    while ssh.poll() is None:
        time.sleep(TICK_S)  # first: ssh needs a moment to serve the port
        for tick in ticks:
            tick()
    return ssh.wait()


def main(argv: list[str]) -> int:
    """Hold the tunnel until it breaks; ``tutor-peer.service`` starts it again."""
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    logging.getLogger("httpx").setLevel(logging.WARNING)
    path = peer_file()
    host = path.read_text(encoding="utf-8").strip() if path.is_file() else ""
    if argv or not host:
        _logger.error("usage: python -m tutor peer, with the other PC in %s", path)
        return os.EX_USAGE
    base = f"http://127.0.0.1:{PORT}"
    page = peer_pages.Page(peer_pages.folder(), peer_pages.far_client(link()))
    copy = peer_pages.Copy(host, ssh_line())
    with (
        peer_pages.served(LocalGuard(page, port=PORT), PORT),
        httpx.Client(base_url=base, timeout=TIMEOUT_S, trust_env=False) as client,
        subprocess.Popen(command(host)) as ssh,
    ):
        try:
            return follow(ssh, Mirror(client).tick, copy.tick)
        finally:
            copy.stop()
            ssh.terminate()
