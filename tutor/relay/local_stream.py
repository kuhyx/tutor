# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The desktop page's live listens, served from the local copy.

``GET /api/mirror/<path>.json`` speaks RTDB's event stream (``put`` and
``patch`` frames, ``keep-alive``) for ``live``, ``presence/workers``,
``sessions/{sid}`` and ``requests`` (ranged by ``startAt``). The values are
this worker's own writes (``local_first``), seeded from the local data the
first time, so the page's live tutoring needs no Firebase at all.
"""

from __future__ import annotations

import asyncio
import json
import logging
from typing import TYPE_CHECKING, Any, Final

from starlette.responses import PlainTextResponse, StreamingResponse
from starlette.routing import Route

from tutor.history import SESSION_ID
from tutor.relay.rtdb import ROOT

if TYPE_CHECKING:
    from collections.abc import AsyncIterator

    from starlette.requests import Request
    from starlette.responses import Response

    from tutor.relay.local_first import LocalFirst, Parts
    from tutor.relay.worker import Relay

_logger = logging.getLogger(__name__)
PATH: Final = "/api/mirror/{path:path}"
KEEP_ALIVE_S: Final = 30.0
_SESSION_DEPTH: Final = 2  # sessions/{sid}


def parts_of(raw: str) -> Parts | None:
    """The root-relative node of a mirror URL path, or ``None`` (not served)."""
    path = raw.removesuffix(".json").strip("/")
    if not path.startswith(f"{ROOT}/"):
        return None
    parts = tuple(path[len(ROOT) + 1 :].split("/"))
    if parts in {("live",), ("presence", "workers"), ("requests",)}:
        return parts
    if len(parts) == _SESSION_DEPTH and parts[0] == "sessions":
        return parts if SESSION_ID.fullmatch(parts[1]) else None
    return None


def start_at(query: dict[str, str]) -> str | None:
    """The ``startAt`` key of an ``orderBy="$key"`` query, or ``None``."""
    raw = query.get("startAt")
    if raw is None:
        return None
    try:
        key = json.loads(raw)
    except ValueError as err:
        _logger.warning("mirror listen: startAt %r is not JSON: %s", raw, err)
        return None
    return key if isinstance(key, str) else None


async def seed(relay: Relay, db: LocalFirst, parts: Parts) -> None:
    """Fill ``parts`` from the local data if this worker never wrote it."""
    if db.mirror.knows(parts):
        return
    if parts[0] == "sessions":
        doc = await relay.w.publisher.view(parts[1])
        if doc is not None:
            node = {"meta": doc.meta, "msgs": doc.msgs, "receipts": doc.receipts}
            db.mirror.fill(parts, node)
    elif parts == ("live",):
        db.mirror.fill(parts, relay.w.publisher.live_node())
    elif parts == ("presence", "workers"):
        beat: dict[str, Any] = {**relay.presence.node(), "beat": int(db.now() * 1000)}
        db.mirror.fill(parts, {relay.w.worker: beat})


def _frame(kind: str, payload: object) -> str:
    return f"event: {kind}\ndata: {json.dumps(payload)}\n\n"


def route(relay: Relay, db: LocalFirst) -> Route:
    """The page's local listens."""

    async def handle(request: Request) -> Response:
        parts = parts_of(request.path_params["path"])
        if parts is None:
            return PlainTextResponse("not mirrored", status_code=404)
        await seed(relay, db, parts)
        query = dict(request.query_params)
        ranged = start_at(query) if parts == ("requests",) else None
        sub = db.mirror.subscribe(parts, ranged)

        async def frames() -> AsyncIterator[str]:
            getter: asyncio.Future[tuple[str, dict[str, Any]]] | None = None
            try:
                while True:
                    if getter is None:
                        getter = asyncio.ensure_future(sub.queue.get())
                    done, _ = await asyncio.wait({getter}, timeout=KEEP_ALIVE_S)
                    if not done:  # quiet: tell the page the link is alive
                        yield _frame("keep-alive", None)
                        continue
                    kind, payload = getter.result()
                    getter = None
                    yield _frame(kind, payload)
            finally:
                if getter is not None:
                    getter.cancel()
                db.mirror.unsubscribe(sub)

        return StreamingResponse(
            frames(),
            media_type="text/event-stream",
            headers={"cache-control": "no-store"},
        )

    return Route(PATH, handle, methods=["GET"])
