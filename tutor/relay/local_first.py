# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Local first: every relay write lands in a local copy before Firebase.

The desktop page streams ``live``, ``presence/workers``, ``sessions/{sid}``
and ``requests`` from this copy (``local_stream``), so its live tutoring
never waits on Firebase. A write Firebase cannot take (offline, Firebase
down) is kept and sent later, in order, by one background task; the caller
goes on as if it had landed. The phone sees it once Firebase is back.
"""

from __future__ import annotations

import asyncio
import contextlib
import copy
from dataclasses import dataclass, field
import logging
import re
import time
from typing import TYPE_CHECKING, Any, Final

from rtdb_relay.layout import parts_of
from rtdb_relay.lease import ms

from tutor.relay.rtdb import ROOT, SERVER_TIME, Rtdb, RtdbError

if TYPE_CHECKING:
    from collections.abc import Awaitable, Callable

    import httpx
    from rtdb_relay.seal import Sealer

_logger = logging.getLogger(__name__)
Parts = tuple[str, ...]
RETRY_S: Final = (1.0, 2.0, 4.0, 8.0, 15.0, 30.0)
_STATUS = re.compile(r": HTTP (\d{3})")
_SERVER_ERROR: Final = 500
_BUSY: Final = frozenset({408, 429})  # timeout, too many requests


def transient(err: RtdbError) -> bool:
    """Whether ``err`` may pass by itself (network, token, 5xx, 408, 429)."""
    found = _STATUS.search(str(err))
    if found is None:
        return True
    status = int(found.group(1))
    return status >= _SERVER_ERROR or status in _BUSY


def _clean(value: object, now_ms: int) -> object:
    """``value`` as RTDB stores it: server time resolved, nulls and {} dropped."""
    if value == SERVER_TIME:
        return now_ms
    if isinstance(value, dict):
        out = {str(k): _clean(v, now_ms) for k, v in value.items()}
        return {k: v for k, v in out.items() if v is not None} or None
    if isinstance(value, list):
        return [_clean(v, now_ms) for v in value]
    return value


def _set(tree: dict[str, Any], parts: Parts, value: object) -> None:
    node, trail = tree, []
    for part in parts[:-1]:
        child = node.get(part)
        if not isinstance(child, dict):
            if value is None:
                return
            child = node[part] = {}
        trail.append((node, part))
        node = child
    if value is None:
        node.pop(parts[-1], None)
    else:
        node[parts[-1]] = value
    for parent, part in reversed(trail):  # RTDB keeps no empty object
        if parent.get(part) == {}:
            parent.pop(part)


def _fill(old: object, new: object) -> object:
    """``new`` under ``old``: what ``old`` holds wins."""
    if isinstance(old, dict) and isinstance(new, dict):
        return {**new, **{k: _fill(v, new.get(k)) for k, v in old.items()}}
    return new if old is None else old


@dataclass
class Sub:
    """One local listener: its path, key range and event queue."""

    parts: Parts
    start_at: str | None = None
    queue: asyncio.Queue[tuple[str, dict[str, Any]]] = field(
        default_factory=asyncio.Queue
    )

    def ranged(self, data: object) -> object:
        """``data`` at the listened path, keys before ``start_at`` cut."""
        if self.start_at is None or not isinstance(data, dict):
            return data
        return {k: v for k, v in data.items() if k >= self.start_at} or None


class Mirror:
    """The local copy of what this worker wrote (root-relative paths)."""

    def __init__(self) -> None:
        """Empty: nothing known yet."""
        self.tree: dict[str, Any] = {}
        self.known: set[Parts] = set()
        self.subs: list[Sub] = []

    def get(self, parts: Parts) -> object:
        """The value at ``parts`` (``None`` when absent)."""
        node: Any = self.tree
        for part in parts:
            if not isinstance(node, dict):
                return None
            node = node.get(part)
        return copy.deepcopy(node)

    def knows(self, parts: Parts) -> bool:
        """Whether ``parts`` (or a node above it) was written or seeded."""
        return any(parts[:i] in self.known for i in range(len(parts) + 1))

    def put(self, parts: Parts, value: object) -> None:
        """Set ``parts`` to ``value`` and tell the listeners."""
        _set(self.tree, parts, copy.deepcopy(value))
        self.known.add(parts)
        self._notify("put", parts, value)

    def patch(self, parts: Parts, children: dict[str, Any]) -> None:
        """Set each child of ``parts`` and tell the listeners."""
        for key, value in children.items():
            _set(self.tree, (*parts, key), copy.deepcopy(value))
            self.known.add((*parts, key))
        self._notify("patch", parts, children)

    def fill(self, parts: Parts, value: object) -> None:
        """Seed ``parts`` from the local data where nothing was written."""
        merged = _fill(self.get(parts), copy.deepcopy(value))
        _set(self.tree, parts, merged)
        self.known.add(parts)
        self._notify("put", parts, merged)

    def subscribe(self, parts: Parts, start_at: str | None = None) -> Sub:
        """A listener on ``parts``; its first event is the snapshot."""
        sub = Sub(parts, start_at)
        snapshot = sub.ranged(self.get(parts))
        sub.queue.put_nowait(("put", {"path": "/", "data": snapshot}))
        self.subs.append(sub)
        return sub

    def unsubscribe(self, sub: Sub) -> None:
        """Stop telling ``sub``."""
        with contextlib.suppress(ValueError):
            self.subs.remove(sub)

    def _notify(self, kind: str, parts: Parts, data: object) -> None:
        for sub in self.subs:
            event = self._event_for(sub, kind, parts, data)
            if event is not None:
                sub.queue.put_nowait(event)

    def _event_for(
        self, sub: Sub, kind: str, parts: Parts, data: object
    ) -> tuple[str, dict[str, Any]] | None:
        size = len(sub.parts)
        if parts[:size] == sub.parts:
            rel = parts[size:]
            if rel and sub.start_at is not None and rel[0] < sub.start_at:
                return None
            if not rel:
                data = sub.ranged(data)
                if kind == "patch" and isinstance(data, dict) and not data:
                    return None
            return kind, {"path": "/" + "/".join(rel), "data": data}
        if sub.parts[: len(parts)] == parts:  # a write above: send it whole
            return "put", {"path": "/", "data": sub.ranged(self.get(sub.parts))}
        return None


class LocalFirst(Rtdb):
    """The worker's RTDB client: local copy first, Firebase when it can."""

    def __init__(
        self,
        database_url: str,
        token: Callable[[], Awaitable[str]],
        client: httpx.AsyncClient | None = None,
        *,
        root: str = ROOT,
        sealer: Sealer | None = None,
    ) -> None:
        """Start empty and online (``now`` is the wall clock; tests set it)."""
        super().__init__(database_url, token, client, root=root, sealer=sealer)
        self.mirror = Mirror()
        self.now: Callable[[], float] = time.time
        self.offline = False
        self.dirty: dict[Parts, None] = {}
        # The last value each plain read got, for reads while Firebase is out.
        self.last_read: dict[Parts, object] = {}
        self._flusher: asyncio.Task[None] | None = None

    def at(self, root: str) -> Rtdb:
        """A plain (unsealed, not mirrored) client on ``root``."""
        return self.like(Rtdb).at(root)

    async def get(self, path: str, params: dict[str, str] | None = None) -> object:
        """Read Firebase; while it is out, the copy or the last value read."""
        parts = tuple(parts_of(path))
        try:
            value = await super().get(path, params)
        except RtdbError as err:
            if params or not transient(err):
                raise
            if self.mirror.knows(parts):
                return self.mirror.get(parts)
            if parts not in self.last_read:
                raise
            _logger.warning("Firebase unreachable (%s); %s read from before", err, path)
            return copy.deepcopy(self.last_read[parts])
        if not params:
            self.last_read[parts] = copy.deepcopy(value)
        return value

    def _local(self, path: str, value: object) -> tuple[Parts, object]:
        return tuple(parts_of(path)), _clean(value, ms(self.now()))

    async def put(self, path: str, value: object) -> object:
        """Write locally, then to Firebase (kept for later if it cannot)."""
        parts, local = self._local(path, value)
        self.mirror.put(parts, local)
        if not self.offline:
            try:
                return await super().put(path, value)
            except RtdbError as err:
                self._went_offline(err)
                _logger.warning("Firebase unreachable (%s); writes kept for later", err)
        self._keep(parts)
        return local

    async def patch(self, path: str, value: dict[str, Any]) -> None:
        """Merge locally, then in Firebase (kept for later if it cannot)."""
        parts, local = self._local(path, value)
        kept = local if isinstance(local, dict) else {}
        children = {str(k): kept.get(str(k)) for k in value}
        self.mirror.patch(parts, children)
        if not self.offline:
            try:
                await super().patch(path, value)
            except RtdbError as err:
                self._went_offline(err)
                _logger.warning("Firebase unreachable (%s); writes kept for later", err)
            else:
                return
        for key in value:
            self._keep((*parts, str(key)))

    async def delete(self, path: str, if_match: str | None = None) -> None:
        """Remove locally, then in Firebase; a conditional delete is remote only."""
        if if_match:
            await super().delete(path, if_match)
            self.mirror.put(tuple(parts_of(path)), None)
            return
        parts = tuple(parts_of(path))
        self.mirror.put(parts, None)
        if not self.offline:
            try:
                await super().delete(path)
            except RtdbError as err:
                self._went_offline(err)
                _logger.warning("Firebase unreachable (%s); writes kept for later", err)
            else:
                return
        self._keep(parts)

    async def put_etag(
        self, path: str, value: object, if_match: str
    ) -> tuple[Any, str]:
        """A conditional PUT: Firebase first, the copy only once it landed."""
        stored, etag = await super().put_etag(path, value, if_match)
        self.mirror.put(*self._local(path, value))
        return stored, etag

    def _went_offline(self, err: RtdbError) -> None:
        if not transient(err):
            raise err
        self.offline = True

    def _keep(self, parts: Parts) -> None:
        if not any(parts[:i] in self.dirty for i in range(len(parts))):
            for kept in [k for k in self.dirty if k[: len(parts)] == parts]:
                del self.dirty[kept]
            self.dirty[parts] = None
        if self._flusher is None or self._flusher.done():
            self._flusher = asyncio.create_task(self._flush_forever())

    async def flush(self) -> bool:
        """Send every kept write as the copy now holds it (False: still offline)."""
        while self.dirty:
            parts = next(iter(self.dirty))
            path, value = "/".join(parts), self.mirror.get(parts)
            try:
                if value is None:
                    await Rtdb.delete(self, path)
                else:
                    await Rtdb.put(self, path, value)
            except RtdbError as err:
                if transient(err):
                    return False
                _logger.warning("kept write to %s refused, dropped: %s", path, err)
            self.dirty.pop(parts, None)
        self.offline = False
        _logger.warning("Firebase reachable again; kept writes sent")
        return True

    async def _flush_forever(self) -> None:
        attempt = 0
        while True:
            await asyncio.sleep(RETRY_S[min(attempt, len(RETRY_S) - 1)])
            attempt += 1
            if await self.flush():
                return

    async def aclose(self) -> None:
        """Try the kept writes once more, then close."""
        if self._flusher is not None:
            self._flusher.cancel()
            with contextlib.suppress(asyncio.CancelledError):
                await self._flusher
        if self.dirty:
            with contextlib.suppress(RtdbError, TimeoutError):
                await asyncio.wait_for(self.flush(), 5)
        await super().aclose()
