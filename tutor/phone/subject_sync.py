# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The phone's subjects: its changes go to the PC, the PC's copy comes back.

A subject's change set stays ``pending`` until the PC has taken it and
published the result; only then is the PC's copy written over the phone's.
"""

from __future__ import annotations

import logging
from typing import TYPE_CHECKING, Any, Final

from crdt_sync import E2eLockedError, E2eWrongPassphraseError

from tutor.curriculum.ids import ulid, valid_id
from tutor.curriculum.subject_store import LOCK, read_json, write_json
from tutor.phone import changes
from tutor.relay import hooks

if TYPE_CHECKING:
    from collections.abc import Awaitable
    from pathlib import Path

    from tutor.phone import uplink
    from tutor.phone.relay import PhoneRelay

STATE: Final = "phone_sync.json"
_LATER: Final = "the subject is in use, its new copy waits for the next round"
_FAILURES: Final = (*hooks.BASE_ERRORS, E2eLockedError, E2eWrongPassphraseError)


def _code(err: BaseException) -> str:
    """What ``/api/phone/status`` says of ``err``: never its text."""
    if isinstance(err, E2eWrongPassphraseError):
        return "wrong_passphrase"
    return "locked" if isinstance(err, E2eLockedError) else "sync_failed"


_logger = logging.getLogger(__name__)


def node_of(value: object) -> dict[str, Any]:
    """``value`` if it is an object, else an empty one."""
    return value if isinstance(value, dict) else {}


class SubjectSync:
    """What the sync remembers, and its subject step."""

    def __init__(self, relay: PhoneRelay) -> None:
        """Read what was sent from ``relay``'s data dir."""
        self.relay = relay
        self.failure: str | None = None  # of the round that runs
        self.error: str | None = None  # of the last round that ended
        stored = read_json(self._root / STATE, {})
        self.state: dict[str, Any] = {
            "lines": {},
            "subjects": {},
            "pushed": [],
            "cursors": {},
            "catalog": None,
            "profile": None,
            "synced_at": None,
            **node_of(stored),
        }

    # -- plumbing ----------------------------------------------------------
    @property
    def _root(self) -> Path:
        return self.relay.w.engine.store.root

    def _folder(self, subject: str) -> Path:
        return self.relay.w.engine.ctx.subjects.dir(subject)

    def _save(self) -> None:
        write_json(self._root / STATE, self.state)

    async def _guarded(self, name: str, step: Awaitable[None]) -> bool:
        try:
            await step
        except _FAILURES as err:
            _logger.warning("phone sync, %s: %s: %s", name, type(err).__name__, err)
            self.failure = _code(err)
            return False
        return True

    # -- subjects ------------------------------------------------------------
    async def _subjects(self, db: uplink.Uplink) -> None:
        catalog = await db.get("rev/catalog")
        moved = catalog is None or catalog != self.state["catalog"]
        remote: set[str] = set()
        if moved:
            listed = node_of(await db.get("subjects", {"shallow": "true"}))
            remote = {s for s in listed if valid_id(s)}
        mine = set(self.relay.w.engine.ctx.subjects.subjects())
        done = True
        for subject in sorted(remote | mine | set(self.state["subjects"])):
            done = (
                await self._guarded(
                    f"subject {subject}", self._subject(db, subject, moved=moved)
                )
                and done
            )
        if done:
            self.state["catalog"] = catalog
            self._save()

    async def _subject(self, db: uplink.Uplink, subject: str, *, moved: bool) -> None:
        entry = node_of(self.state["subjects"].get(subject))
        if entry.get("pending") and not await self._settle(db, subject, entry):
            return
        known = entry.get("rev")
        pc = known
        if moved or known is None:
            found = await db.get(f"subjects/{subject}/meta")
            rev = node_of(found).get("rev")
            pc = rev if isinstance(rev, int) else None
        parts = changes.read(self._folder(subject))
        local = changes.rev_of(parts)
        if local is None:
            if pc is not None:
                await self._adopt(db, subject, None)
        elif local != entry.get("local"):
            await self._change(db, subject, parts, pc)
        elif pc is not None and pc != known:
            await self._adopt(db, subject, local)

    async def _settle(
        self, db: uplink.Uplink, subject: str, entry: dict[str, Any]
    ) -> bool:
        """Send or finish the waiting change set; True once the PC has it."""
        pending, dev = entry["pending"], self.relay.w.worker
        node = f"phone/{dev}/subjects/{subject}/{pending['ulid']}"
        if not pending["sent"]:
            await db.put(node, pending["body"])
            pending["sent"] = True
            self._save()
        taken = node_of(await db.get(f"phone/{dev}/taken/{pending['ulid']}"))
        if not isinstance(taken.get("rev"), int):
            return False
        published = node_of(await db.get(f"subjects/{subject}/meta")).get("rev")
        # None: the PC removed the subject since, so there is nothing to adopt.
        if isinstance(published, int) and published < taken["rev"]:
            return False
        await db.delete(node)
        entry.update(base=pending["base"], local=pending["local"], rev=None)
        del entry["pending"]
        self._save()
        return True

    async def _change(
        self, db: uplink.Uplink, subject: str, parts: dict[str, Any], pc: int | None
    ) -> None:
        """The phone's copy moved: make its change set, or find there is none."""
        entry = self.state["subjects"].setdefault(subject, {})
        base = entry.get("base")
        local = changes.rev_of(parts)
        if base is None and pc is not None:
            theirs = await self._fetch(db, subject)
            if changes.hashes(theirs) == changes.hashes(parts):
                await self._adopt(db, subject, local)
                return
        body = changes.body(parts, base or {}, new=base is None and pc is None)
        if body is None:  # only fields each side works out for itself
            entry["local"] = local
            self._save()
            if pc is not None and pc != entry.get("rev"):
                await self._adopt(db, subject, local)
            return
        entry["pending"] = {
            "ulid": ulid(int(self.relay.w.now() * 1000)),
            "local": local,
            "base": changes.hashes(parts),
            "body": body,
            "sent": False,
        }
        self._save()
        await self._settle(db, subject, entry)

    async def _fetch(self, db: uplink.Uplink, subject: str) -> dict[str, Any]:
        remote = {p: await db.get(f"subjects/{subject}/{p}") for p in changes.PARTS}
        parts = changes.shaped(remote)
        if parts is None:
            msg = "the published subject has an unknown shape"
            raise ValueError(msg)
        return parts

    async def _adopt(self, db: uplink.Uplink, subject: str, local: int | None) -> None:
        """Write the PC's copy over the phone's, unless that moved meanwhile."""
        parts = await self._fetch(db, subject)
        engine = self.relay.w.engine
        if (
            engine.session_id
            and engine.source.subject == subject
            and engine.card is not None
            and engine.card.id not in parts["cards"]
        ):
            raise RuntimeError(_LATER)  # the card being taught must not vanish
        where = self._folder(subject)
        curriculum = self.relay.curriculum
        if curriculum.lock.locked():  # cards are being made: minutes, so not now
            raise RuntimeError(_LATER)
        async with curriculum.lock:
            # No await from here to the write: a reply cannot start in between.
            if not self.relay.inbox.idle():
                raise RuntimeError(_LATER)
            with LOCK:
                if changes.rev_of(changes.read(where)) != local:
                    raise RuntimeError(_LATER)
                changes.write(where, parts)
        rev = changes.rev_of(parts)
        self.state["subjects"][subject] = {
            "rev": rev,
            "local": rev,
            "base": changes.hashes(parts),
        }
        self._save()
        curriculum.forget(subject)
        await curriculum.sync()
