# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The phone's one client of the real database, and the login that opens it.

It reads what the PC publishes and writes only the phone's own event log and
its own part of ``phone/``: every other write is refused before it is sent.
The login is held in memory only; no secret of it goes into an error or a log.
"""

from __future__ import annotations

import base64
from dataclasses import dataclass, field
import re
from typing import TYPE_CHECKING, Any, Final

from crdt_sync import E2eKey

from tutor.curriculum.ids import valid_eid, valid_id
from tutor.history import SESSION_ID
from tutor.relay import e2e
from tutor.relay.rtdb import Rtdb, RtdbError, within

if TYPE_CHECKING:
    import httpx

_NAMESPACE: Final = re.compile(r"(sandbox/[a-z0-9_-]+)?", re.ASCII)
_KEY_BYTES: Final = 32
_LINE: Final = re.compile(r"l\d{5,}", re.ASCII)
_MARGIN_MS: Final = 30_000  # a token this close to its end is not used


def _text(body: dict[str, Any], name: str) -> str:
    value = body.get(name) or ""
    if not isinstance(value, str):
        msg = f"{name} is not text"
        raise TypeError(msg)
    return value


@dataclass(frozen=True)
class Login:
    """``POST /api/phone/login``'s body."""

    database_url: str = field(repr=False)
    token: str = field(repr=False)
    expires_at_ms: int
    key: bytes | None = field(repr=False)
    passphrase: str = field(repr=False)
    namespace: str

    @classmethod
    def parse(cls, body: object) -> Login:
        """The login in ``body``.

        Raises:
            TypeError: A field has the wrong type (its value is never named).
            ValueError: A field is wrong (likewise).
        """
        if not isinstance(body, dict) or body.get("v") != 1:
            msg = "not a login of version 1"
            raise ValueError(msg)
        url = _text(body, "database_url").rstrip("/")
        namespace = _text(body, "namespace")
        expires = body.get("expires_at_ms") or 0
        encoded = _text(body, "key")
        key = base64.b64decode(encoded, validate=True) if encoded else None
        if not url.startswith("https://"):
            msg = "database_url is not https"
            raise ValueError(msg)
        if not _NAMESPACE.fullmatch(namespace):
            msg = "bad namespace"
            raise ValueError(msg)
        if not isinstance(expires, int):
            msg = "expires_at_ms is not a number"
            raise TypeError(msg)
        if key is not None and len(key) != _KEY_BYTES:
            msg = "the key has the wrong length"
            raise ValueError(msg)
        passphrase = _text(body, "passphrase")
        if key is None and not passphrase:
            msg = "neither a key nor a passphrase"
            raise ValueError(msg)
        token = _text(body, "id_token")
        return cls(url, token, expires, key, passphrase, namespace)

    def usable(self, now_ms: int) -> bool:
        """Whether there is a token that has not ended (0: end unknown)."""
        if not self.token:
            return False
        return not self.expires_at_ms or now_ms < self.expires_at_ms - _MARGIN_MS


def _may_write(method: str, parts: list[str], device: str) -> bool:
    """Whether the phone ``device`` may ``method`` the node at ``parts``."""
    match parts:
        case ["log", dev, eid]:
            return dev == device and valid_eid(eid)
        case ["phone", dev, "sessions", sid, *rest]:
            whole = method == "DELETE" and not rest
            line = method == "PUT" and len(rest) == 1 and rest[0].startswith("l")
            return dev == device and bool(SESSION_ID.fullmatch(sid)) and (whole or line)
        case ["phone", dev, "subjects", subject, ulid]:
            return dev == device and valid_id(subject) and valid_eid(ulid)
        case _:
            return False


def _may_patch(parts: list[str], device: str) -> bool:
    """Whether the phone ``device`` may merge new entries into ``parts``."""
    match parts:
        case ["log", dev]:
            return dev == device
        case ["phone", dev, "sessions", sid]:
            return dev == device and bool(SESSION_ID.fullmatch(sid))
        case _:
            return False


class Uplink(Rtdb):
    """An :class:`Rtdb` that writes nothing but the phone's own nodes.

    ``device`` is set on the one client :func:`connect` makes; a client from
    ``at()`` has none, so it can write nothing at all.
    """

    device: str = ""

    async def _call(self, method: str, path: str, **kw: object) -> httpx.Response:
        if method != "GET":
            parts, dev = path.strip("/").split("/"), self.device
            allowed = _may_patch if method == "PATCH" else None
            if not dev or not (
                allowed(parts, dev)
                if allowed
                else method in {"PUT", "DELETE"} and _may_write(method, parts, dev)
            ):
                msg = f"{method} {path}: the phone does not write there"
                raise RtdbError(msg)
        return await super()._call(method, path, **kw)

    async def patch(self, path: str, value: dict[str, Any]) -> None:
        """Add ``value``'s entries to the phone's log or one of its sessions.

        Raises:
            RtdbError: A key is not an event id or a line, or a value is empty.
        """
        valid = valid_eid if path.startswith("log/") else _LINE.fullmatch
        if not all(valid(k) and v is not None for k, v in value.items()):
            msg = f"PATCH {path}: the phone does not write that"
            raise RtdbError(msg)
        await super().patch(path, value)


async def connect(
    login: Login, device: str, client: httpx.AsyncClient | None = None
) -> Uplink:
    """The unlocked client of ``login``, writing as ``device``."""

    async def token() -> str:
        return login.token

    root = within(login.namespace, e2e.ROOT)
    db = Uplink(login.database_url, token, client, root=root)
    db.namespace = login.namespace
    if login.key is not None:
        key = E2eKey.from_bytes(login.key)
    else:
        key = await e2e.unlock(db, login.passphrase)
    db.sealer = e2e.Sealer(key.cipher(), root)
    db.device = device
    return db
