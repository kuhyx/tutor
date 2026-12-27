# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""What only the phone server answers: ``/api/phone/*``.

The login is taken into memory and nothing of it is ever echoed or logged.
"""

from __future__ import annotations

import asyncio
import logging
import re
from typing import TYPE_CHECKING, Any, Final

from starlette.responses import JSONResponse
from starlette.routing import Route

from tutor.phone import llama, reach, uplink
from tutor.relay.protocol import RequestError

if TYPE_CHECKING:
    from starlette.requests import Request

    from tutor.phone.relay import PhoneRelay
    from tutor.phone.sync import PhoneSync

HANDOVER_WAIT: Final = 15.0  # s; the app gives a call 20
_KEY: Final = re.compile(r"[A-Za-z0-9_-]+", re.ASCII)
_logger = logging.getLogger(__name__)


def _may(method: str, parts: list[str]) -> bool:
    """Whether the app may ``method`` the local node at ``parts``."""
    if not all(_KEY.fullmatch(p) for p in parts):
        return False
    match (method, parts):
        case (_, ["prefs", *_]):
            return True
        case ("GET", ["subjects" | "stats", _, *_] | ["session_index", *_]):
            return True
        case ("PUT", ["uploads", _, _]):
            return True
        case _:
            return False


def _refused(error: str, status: int) -> JSONResponse:
    return JSONResponse({"error": error}, status_code=status)


async def _body(request: Request) -> object:
    """The request's JSON, ``None`` when it is not JSON."""
    try:
        return await request.json()
    except ValueError as err:  # its text could quote a secret: the type only
        _logger.warning("a body is not JSON: %s", type(err).__name__)
        return None


class Routes:
    """The handlers, on one relay and its sync."""

    def __init__(self, relay: PhoneRelay, sync: PhoneSync, probe: reach.Reach) -> None:
        """Answer for ``relay``; ``probe`` says whether Claude is reachable."""
        self.relay, self.sync, self.probe = relay, sync, probe
        self._rounds: set[asyncio.Task[bool]] = set()

    def routes(self) -> list[Route]:
        """The routes to add in front of the app's."""
        node = "/api/phone/node/{path:path}"
        return [
            Route("/api/phone/login", self.login, methods=["POST"]),
            Route("/api/phone/status", self.status, methods=["GET"]),
            Route("/api/phone/handover", self.handover, methods=["POST"]),
            Route(node, self.node, methods=["GET", "PUT"]),
        ]

    async def login(self, request: Request) -> JSONResponse:
        """Take the database login, and sync with it."""
        body = await _body(request)
        try:
            login = uplink.Login.parse(body)
        except (TypeError, ValueError) as err:
            _logger.warning("a login was refused: %s", err)
            return _refused("not a usable login", 400)
        self.sync.log_in(login)
        return JSONResponse({})

    async def status(self, _request: Request) -> JSONResponse:
        """What is open, what waits for the PC and who would answer."""
        answers = await asyncio.to_thread(self._answers)
        return JSONResponse(
            {
                "v": 1,
                "device": self.relay.w.worker,
                "live": self.relay.w.engine.session_id or None,
                **self.sync.status(),
                "answers": answers,
            }
        )

    def _answers(self) -> str:
        if reach.logged_in() and self.probe.online():
            return "phone_claude"
        return "phone_model" if llama.ready() else "none"

    async def handover(self, _request: Request) -> JSONResponse:
        """Let go of the live session, then send it; a slow round goes on."""
        try:
            sid = await self.relay.hand_over()
        except RequestError as err:
            _logger.warning("no handover: %s", err)
            return _refused("busy", 409)
        task = asyncio.create_task(self.sync.sync())
        self._rounds.add(task)
        task.add_done_callback(self._rounds.discard)
        done, _ = await asyncio.wait({task}, timeout=HANDOVER_WAIT)
        return JSONResponse({"session": sid, "synced": bool(done) and task.result()})

    async def node(self, request: Request) -> JSONResponse:
        """Read or write one node of the phone's own tree."""
        path = request.path_params["path"]
        if not _may(request.method, path.split("/")):
            return _refused("not a node the app may use", 404)
        db = self.relay.w.rtdb
        if request.method == "GET":
            return JSONResponse(await db.get(path))
        body: Any = await _body(request)
        if not isinstance(body, dict) or "value" not in body:
            return _refused("a value is needed", 400)
        await db.put(path, body["value"])
        return JSONResponse({})
