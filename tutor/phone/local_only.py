# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The relay's database on the phone: a tree in memory, never the network.

The lanes, the publisher and the curriculum sync write here exactly what they
write to Firebase on the PC, and the app reads it through ``local_stream``.
So phone mode works offline from the first second, and it cannot claim a
request, beat presence or publish a session in the PC's tree by mistake.
"""

from __future__ import annotations

import json
import time
from typing import TYPE_CHECKING, Any, NoReturn, cast

from rtdb_relay.layout import parts_of
from rtdb_relay.lease import ms

from tutor.phone.units import base_hash
from tutor.relay.local_first import Mirror, _clean
from tutor.relay.rtdb import NULL_ETAG, ConflictError, Rtdb, RtdbError, within

if TYPE_CHECKING:
    from collections.abc import Callable

    from rtdb_relay.seal import Sealer


class _Open:
    """A stand-in sealer: nothing leaves the process, so nothing is sealed.

    The relay's startup unlocks a database that has no sealer; this one says
    "already unlocked".
    """


async def _no_token() -> str:
    msg = "the phone's local database has no token"
    raise RtdbError(msg)


class LocalOnly(Rtdb):
    """An :class:`Rtdb` whose every call works on a :class:`Mirror`."""

    def __init__(self, mirror: Mirror | None = None, root: str | None = None) -> None:
        """Start empty (``mirror``: share another client's tree)."""
        super().__init__("http://127.0.0.1:9", _no_token)
        if root is not None:
            self.root = root
        self.sealer = cast("Sealer", _Open())
        self.mirror = mirror or Mirror()
        self.now: Callable[[], float] = time.time

    def at(self, root: str) -> Rtdb:
        """A client on ``root``; still local, with a tree of its own."""
        found = self._others.setdefault(root, Mirror())
        other = LocalOnly(found, within(self.namespace, root))
        other.now = self.now
        return other

    @property
    def _others(self) -> dict[str, Mirror]:
        return self.__dict__.setdefault("_other_trees", {})

    async def _call(self, method: str, path: str, **_kw: object) -> NoReturn:
        """The one door to the network: shut."""
        msg = f"{method} {path}: the phone's local database never goes online"
        raise RtdbError(msg)

    async def open_stream(self, path: str, **_kw: object) -> NoReturn:
        """No stream either: local readers subscribe to the mirror."""
        await self._call("STREAM", path)

    async def get(self, path: str, params: dict[str, str] | None = None) -> object:
        """The value at ``path``; ``shallow`` and a key range as RTDB does."""
        value = self.mirror.get(tuple(parts_of(path)))
        if not params or not isinstance(value, dict):
            return value
        if params.get("shallow") == "true":
            return dict.fromkeys(value, True)
        start = json.loads(params.get("startAt", '""'))
        return {k: v for k, v in sorted(value.items()) if k >= start} or None

    async def get_etag(self, path: str) -> tuple[Any, str]:
        """The value and an ETag made from it."""
        value = await self.get(path)
        return value, _etag(value)

    async def put(self, path: str, value: object) -> object:
        """Set ``path``; returns the value as stored."""
        local = _clean(value, ms(self.now()))
        self.mirror.put(tuple(parts_of(path)), local)
        return local

    async def put_etag(
        self, path: str, value: object, if_match: str
    ) -> tuple[Any, str]:
        """Set ``path`` only while it still holds what ``if_match`` was read from."""
        await self._match(path, if_match)
        stored = await self.put(path, value)
        return stored, _etag(stored)

    async def patch(self, path: str, value: dict[str, Any]) -> None:
        """Set each child (``None`` deletes it)."""
        cleaned = _clean(value, ms(self.now()))
        kept = cleaned if isinstance(cleaned, dict) else {}
        children = {str(k): kept.get(str(k)) for k in value}
        self.mirror.patch(tuple(parts_of(path)), children)

    async def delete(self, path: str, if_match: str | None = None) -> None:
        """Remove ``path`` (with ``if_match``: only if unchanged)."""
        if if_match:
            await self._match(path, if_match)
        self.mirror.put(tuple(parts_of(path)), None)

    async def _match(self, path: str, if_match: str) -> None:
        value, etag = await self.get_etag(path)
        if etag != if_match:
            raise ConflictError(path, value, etag)


def _etag(value: object) -> str:
    return NULL_ETAG if value is None else base_hash(value)
