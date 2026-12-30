# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The tutor's page from this PC's disk, everything else from the other PC.

Through the tunnel (:mod:`tutor.peer`) and a phone's hotspot the page came last:
its drawing engine alone is 5 MB, so the window stayed white for a minute, and
every deploy there made the browser load all of it again (measured 2026-12-24).
So rsync keeps a copy of the page's files here, which costs little once it is
there, and :class:`Page` answers with it. A file the copy lacks, the sign-in
routes under ``/app/`` and the whole API are asked of the other PC.

rsync puts the new files in place together, at its end: the copy is one build,
at most a few minutes older than the other PC's.
"""

from __future__ import annotations

from contextlib import contextmanager
import logging
from pathlib import Path
import socket
import stat
import subprocess
import threading
import time
from typing import TYPE_CHECKING, Final

import httpx
from starlette.background import BackgroundTask
from starlette.requests import Request
from starlette.responses import PlainTextResponse, Response, StreamingResponse
import uvicorn

from tutor.webapp import Revalidated

if TYPE_CHECKING:
    from collections.abc import Callable, Iterator, Sequence

    from starlette.types import ASGIApp, Receive, Scope, Send

_logger = logging.getLogger(__name__)
REFRESH_S: Final = 300.0
STOP_S: Final = 5.0
SOURCE: Final = ".local/lib/tutor-live/current/app/build/web/"
# Chromium draws with canvaskit/chromium; the other engines are 30 MB.
_WANTED: Final = (
    "--exclude=*.symbols",
    "--exclude=*.map",
    "--include=/canvaskit/chromium/",
    "--exclude=/canvaskit/*",
)
# These belong to one connection, not to the message (RFC 9110, 7.6.1).
_HOP: Final = frozenset({b"connection", b"keep-alive", b"transfer-encoding"})


def folder() -> Path:
    """Where the copy lives."""
    return Path.home() / ".cache" / "tutor" / "peer-page"


class Copy:
    """Keeps the copy up to date, beside the caller's own work."""

    def __init__(
        self,
        host: str,
        ssh: Sequence[str],
        *,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        """Copy from ``host`` through the command ``ssh``."""
        self._line = [
            *("rsync", "-rltz", "--delete", "--delay-updates", "--timeout=60"),
            *_WANTED,
            *("-e", " ".join(ssh)),
            f"{host}:{SOURCE}",
            f"{folder()}/",
        ]
        self._clock = clock
        self._started: float | None = None
        self._run: subprocess.Popen[bytes] | None = None

    def tick(self) -> None:
        """Start a run when it is time. A failed one says why itself."""
        now = self._clock()
        if self._run is not None and self._run.poll() is None:
            return
        if self._started is not None and now - self._started < REFRESH_S:
            return
        folder().mkdir(parents=True, exist_ok=True)
        self._started, self._run = now, subprocess.Popen(self._line)

    def stop(self) -> None:
        """End a run that is still going; the next one takes it from there."""
        if self._run is not None:
            self._run.terminate()
            self._run.wait()


def far_client(link: Path) -> httpx.AsyncClient:
    """Asks the other PC through the tunnel's socket ``link``."""
    # Its server drops an idle connection after 5 s: never reuse one that old.
    limits = httpx.Limits(keepalive_expiry=2.0)
    transport = httpx.AsyncHTTPTransport(uds=str(link), limits=limits)
    # No time limit ends a long answer; a dead tunnel does (ServerAliveInterval).
    return httpx.AsyncClient(transport=transport, timeout=None)


def _kept(headers: list[tuple[bytes, bytes]]) -> list[tuple[bytes, bytes]]:
    return [(name, value) for name, value in headers if name.lower() not in _HOP]


class Page:
    """The tutor's address on this PC (an ASGI app)."""

    def __init__(self, copy: Path, far: httpx.AsyncClient) -> None:
        """Serve the files in ``copy``; ask ``far`` for the rest."""
        self._files = Revalidated(directory=copy, check_dir=False)
        self._far = far

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        """Answer one request."""
        request = Request(scope, receive)
        answer = self._from_copy(request) or await self._from_far(request)
        await answer(scope, receive, send)

    def _from_copy(self, request: Request) -> Response | None:
        path = request.scope["path"]
        if request.method not in {"GET", "HEAD"} or not path.startswith("/app/"):
            return None
        name = path.removeprefix("/app/") or "index.html"
        full, found = self._files.lookup_path(name)
        if found is None or not stat.S_ISREG(found.st_mode):
            return None
        return self._files.file_response(full, found, request.scope)

    async def _from_far(self, request: Request) -> Response:
        query = request.scope["query_string"]
        target = request.scope["raw_path"] + (b"?" + query if query else b"")
        # Built by hand, so no header of httpx's own is added.
        asked = httpx.Request(
            request.method,
            httpx.URL("http://tutor").copy_with(raw_path=target),
            headers=_kept(request.headers.raw),
            content=await request.body() or None,
        )
        try:
            got = await self._far.send(asked, stream=True)
        except httpx.TransportError as exc:
            _logger.warning(
                "The other PC does not answer (%s). %s",
                type(exc).__name__,
                request.scope["path"],
            )
            return PlainTextResponse(f"Offline ({type(exc).__name__})", status_code=502)
        answer = StreamingResponse(
            got.aiter_raw(), got.status_code, background=BackgroundTask(got.aclose)
        )
        answer.raw_headers = _kept(got.headers.raw)
        return answer


@contextmanager
def served(app: ASGIApp, port: int) -> Iterator[None]:
    """Answer on loopback ``port`` from a thread. A port in use is an OSError."""
    server = uvicorn.Server(
        uvicorn.Config(
            app,
            lifespan="off",
            log_level="warning",
            access_log=False,
            date_header=False,  # the other PC's answers carry their own
            server_header=False,
            timeout_graceful_shutdown=1,
        )
    )
    with socket.create_server(("127.0.0.1", port)) as sock:
        thread = threading.Thread(
            target=server.run, kwargs={"sockets": [sock]}, daemon=True
        )
        thread.start()
        try:
            yield
        finally:
            server.should_exit = True
            thread.join(STOP_S)
