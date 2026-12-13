# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The desktop page's fast Send: ``POST /api/relay/{rid}`` on the loopback.

The desktop page is served by this very server, yet its requests went
through Firebase from the browser, and a browser holds only 6 HTTP/1.1
connections to RTDB: a Send waited 7-90 s for a free one (2026-12-13).
Here the page hands the ``req`` node to the server instead. The server
writes it to ``requests/{rid}/req`` itself (so the phone, the done-map and
the claim work as before) and queues it at once, without waiting for the
stream's echo. The page then follows the rid as it always did.
"""

from __future__ import annotations

import logging
from typing import TYPE_CHECKING, Any

from starlette.responses import JSONResponse
from starlette.routing import Route

from tutor.relay.claims import ms
from tutor.relay.protocol import valid_rid
from tutor.relay.rtdb import RtdbError

if TYPE_CHECKING:
    from starlette.requests import Request
    from starlette.responses import Response

    from tutor.relay.worker import Relay

_logger = logging.getLogger(__name__)
PATH = "/api/relay/{rid}"


async def accept(relay: Relay, rid: str, req: object) -> tuple[int, dict[str, Any]]:
    """Write ``req`` for ``rid`` and queue it; returns (HTTP status, body)."""
    if not valid_rid(rid) or not isinstance(req, dict):
        return 400, {"error": "a ULID rid and a req object are needed"}
    try:
        await relay.w.rtdb.put(f"requests/{rid}/req", req)
    except RtdbError as err:
        _logger.warning("local send of %s not written: %s", rid, err)
        return 502, {"error": str(err)}
    node = relay.inbox.tree.get(rid)
    node = node if isinstance(node, dict) else {}
    if "req" not in node:  # the stream's echo may already be here
        # RTDB fills the ``created`` placeholder; until its echo, this clock does.
        created = req.get("created")
        stamp = created if isinstance(created, int) else ms(relay.w.now())
        relay.inbox.tree[rid] = {**node, "req": {**req, "created": stamp}}
    if not relay.w.done.get(rid):
        relay.server.local.add(rid)
    relay.inbox.scan()
    return 202, {"rid": rid}


def route(relay: Relay) -> Route:
    """The loopback route the desktop page sends through."""

    async def handle(request: Request) -> Response:
        try:
            req = await request.json()
        except ValueError as err:
            _logger.warning("local send body is not JSON: %s", err)
            req = None
        status, body = await accept(relay, request.path_params["rid"], req)
        return JSONResponse(body, status_code=status)

    return Route(PATH, handle, methods=["POST"])
