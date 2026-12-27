# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The bearer check in front of every route of the phone server.

Every app on the phone can reach loopback, so ``local_guard``'s same-origin
rule is not enough: without the token claude-phone made for this start,
nothing is served, ``/media/`` and the page included.
"""

from __future__ import annotations

import secrets
from typing import TYPE_CHECKING

from starlette.responses import JSONResponse

if TYPE_CHECKING:
    from starlette.types import ASGIApp, Receive, Scope, Send


class TokenGuard:
    """An ASGI wrapper: 401 for every request without the bearer token."""

    def __init__(self, app: ASGIApp, token: str) -> None:
        """Guard ``app``; an empty token would let anyone in.

        Raises:
            ValueError: ``token`` is empty.
        """
        if not token:
            msg = "the phone server needs a token"
            raise ValueError(msg)
        self._app = app
        self._wanted = f"Bearer {token}".encode()

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        """Pass the lifespan and requests that carry the token."""
        if scope["type"] == "lifespan" or self._allowed(scope):
            await self._app(scope, receive, send)
            return
        refused = JSONResponse({"error": "a bearer token is needed"}, status_code=401)
        await refused(scope, receive, send)

    def _allowed(self, scope: Scope) -> bool:
        if scope["type"] != "http":
            return False
        sent = [v for k, v in scope["headers"] if k == b"authorization"]
        return len(sent) == 1 and secrets.compare_digest(sent[0], self._wanted)
