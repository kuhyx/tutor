# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""What goes between the phone's files and the database, when it is reachable.

Each round sends the phone's own events, the new lines of its sessions and
the change sets of its subjects, and takes in the other devices' events, the
PC's subjects and the profiles. Everything sent is remembered in
``phone_sync.json``, so a round that dies anywhere is simply run again: the
same keys are written again, and no unit of learning appears twice.

A step that fails is logged and the others still run.
"""

from __future__ import annotations

import asyncio
import json
import logging
from typing import TYPE_CHECKING, Any, Final

from tutor.curriculum import log_order
from tutor.curriculum.ids import valid_id
from tutor.curriculum.subject_store import write_json
from tutor.history import SESSION_ID
from tutor.phone import changes, uplink
from tutor.phone.subject_sync import SubjectSync, node_of
from tutor.relay.protocol import DEV

if TYPE_CHECKING:
    from pathlib import Path

    import httpx

    from tutor.phone.relay import PhoneRelay

PERIOD: Final = 20.0  # s between rounds; a login wakes one at once
_PROFILE_EVERY: Final = 300.0  # s; and after each login
_CHUNK: Final = 100  # entries of one PATCH
_logger = logging.getLogger(__name__)


def _lines(path: Path, start: int) -> list[tuple[object, int]]:
    """The finished lines from byte ``start``, each with the byte after it.

    One that is no JSON object is marked broken.
    """
    with path.open("rb") as file:
        file.seek(start)
        data = file.read()
    out: list[tuple[object, int]] = []
    for raw in data.split(b"\n")[:-1]:
        start += len(raw) + 1
        try:
            line = json.loads(raw)
        except ValueError as err:
            _logger.warning("%s: a line is not JSON: %s", path.name, type(err).__name__)
            line = None
        good = isinstance(line, dict) and line
        out.append((line if good else {"type": "broken"}, start))
    return out


def _upload(event: dict[str, Any]) -> dict[str, Any]:
    """``event`` as sent: what says "learned" is marked as the phone's word."""
    node = {k: v for k, v in event.items() if k not in {"dev", "eid"}}
    if node["k"] in {"taught", "checked"}:
        node["phone"] = True
    return node


class PhoneSync(SubjectSync):
    """The phone's side of ``phone/``; idle until a login arrives."""

    def __init__(
        self, relay: PhoneRelay, client: httpx.AsyncClient | None = None
    ) -> None:
        """Sync ``relay``'s data dir; ``client`` is injectable (tests)."""
        super().__init__(relay)
        self.client = client
        self.login: uplink.Login | None = None
        self.woken = asyncio.Event()
        self._db: uplink.Uplink | None = None
        self._one = asyncio.Lock()
        self._stale: list[uplink.Uplink] = []  # clients of older logins
        self._profile_due = 0.0

    def log_in(self, login: uplink.Login) -> None:
        """Use ``login`` from now on, and start a round."""
        if self._db is not None:
            self._stale.append(self._db)
        self.login, self._db, self._profile_due = login, None, 0.0
        self.woken.set()

    async def run(self) -> None:
        """A round every :data:`PERIOD` s and after each login, forever."""
        while True:
            self.woken.clear()
            await self.sync()
            woken = asyncio.ensure_future(self.woken.wait())
            try:  # no timeout error: a due round is nothing to report
                await asyncio.wait({woken}, timeout=PERIOD)
            finally:
                woken.cancel()

    async def sync(self) -> bool:
        """One round; True when every step of it went through."""
        async with self._one:
            # Under the lock: no round is using an old client now.
            while self._stale:
                old = self._stale.pop()
                if self.client is None:  # else it is the caller's
                    await old.aclose()
            self.failure = None
            db = await self._connect()
            if db is None:
                self.error = self.failure
                return False
            done = True
            for step in (
                self._push_events,
                self._pull_events,
                self._subjects,  # before the lines: their row tags name its cards
                self._send_lines,
                self._profile,
            ):
                done = await self._guarded(step.__name__, step(db)) and done
            self.error = self.failure
            if done:
                self.state["synced_at"] = int(self.relay.w.now() * 1000)
                self._save()
            return done

    def status(self) -> dict[str, Any]:
        """``synced_at`` and what is not uploaded yet, from the disk alone."""
        sent = self.state["lines"]
        sessions = sum(
            bool(_lines(p, node_of(sent.get(p.stem)).get("at", 0)))
            for p in self._transcripts()
        )
        subjects = 0
        for subject in self.relay.w.engine.ctx.subjects.subjects():
            entry = node_of(self.state["subjects"].get(subject))
            pending = entry.get("pending")
            rev = changes.rev_of(changes.read(self._folder(subject)))
            if pending:
                subjects += not pending["sent"] or rev != pending["local"]
            else:
                subjects += rev != entry.get("local")
        pushed = set(self.state["pushed"])
        events = sum(e["eid"] not in pushed for e in self._own_events())
        return {
            "synced_at": self.state["synced_at"],
            "error": self.error,
            "refused": sum(e.get("refused", 0) for e in sent.values()),
            "pending": {
                "sessions": sessions,
                "subjects": subjects,
                "events": events,
            },
        }

    # -- plumbing ----------------------------------------------------------
    def _transcripts(self) -> list[Path]:
        found = self.relay.w.publisher.sessions_dir.glob("*.jsonl")
        return sorted(p for p in found if SESSION_ID.fullmatch(p.stem))

    def _own_events(self) -> list[dict[str, Any]]:
        own = self.relay.w.worker
        events = self.relay.w.engine.ctx.log.read()
        return sorted(
            (e for e in events if e["dev"] == own), key=lambda e: str(e["eid"])
        )

    async def _connect(self) -> uplink.Uplink | None:
        login = self.login
        if login is None:
            return None
        if not login.usable(int(self.relay.w.now() * 1000)):
            self.failure = "login_expired"
            return None
        if self._db is None:

            async def open_up() -> None:
                db = await uplink.connect(login, self.relay.w.worker, self.client)
                if self.login is login:  # else a newer login came meanwhile
                    self._db = db

            await self._guarded("unlock", open_up())
        return self._db

    # -- events --------------------------------------------------------------
    async def _push_events(self, db: uplink.Uplink) -> None:
        ctx, own = self.relay.w.engine.ctx, self.relay.w.worker
        lifted = log_order.copies(ctx.log.read(), own, ctx.clock())
        if lifted:
            ctx.log.append(lifted)
        pushed = set(self.state["pushed"])
        waiting = [e for e in self._own_events() if e["eid"] not in pushed]
        for i in range(0, len(waiting), _CHUNK):
            nodes = {e["eid"]: _upload(e) for e in waiting[i : i + _CHUNK]}
            await db.patch(f"log/{own}", nodes)
            self.state["pushed"].extend(nodes)
            self._save()

    async def _pull_events(self, db: uplink.Uplink) -> None:
        ctx, cursors = self.relay.w.engine.ctx, self.state["cursors"]
        for dev in sorted(node_of(await db.get("log", {"shallow": "true"}))):
            if dev == self.relay.w.worker or not DEV.fullmatch(dev):
                continue
            params = {"orderBy": '"$key"'}
            if dev in cursors:
                params["startAt"] = json.dumps(cursors[dev])
            events = node_of(await db.get(f"log/{dev}", params))
            if events:
                ctx.log.mirror(dev, events)
                cursors[dev] = max(events)
                self._save()

    # -- sessions ------------------------------------------------------------
    async def _send_lines(self, db: uplink.Uplink) -> None:
        dev = self.relay.w.worker
        # Oldest first, and a failed write ends the step: the PC relies on both.
        for path in self._transcripts():
            sid = path.stem
            entry = self.state["lines"].setdefault(
                sid, {"sent": 0, "cleared": 0, "at": 0}
            )
            node = f"phone/{dev}/sessions/{sid}"
            lines = _lines(path, entry["at"])
            for i in range(0, len(lines), _CHUNK):
                chunk, sent = lines[i : i + _CHUNK], entry["sent"]
                numbered = {
                    f"l{sent + n:05d}": line for n, (line, _) in enumerate(chunk, 1)
                }
                await db.patch(node, numbered)
                entry.update(sent=sent + len(chunk), at=chunk[-1][1])
                self._save()
            if (
                entry["cleared"] == entry["sent"]
                or sid == self.relay.w.engine.session_id
            ):
                continue
            taken = node_of(await db.get(f"phone/{dev}/taken/{sid}"))
            if taken.get("n", 0) >= entry["sent"]:
                entry["refused"] = taken.get("refused", 0)
                if entry["refused"]:  # the PC did not take them: keep them
                    _logger.warning("%s: the PC refused lines; they stay", sid)
                else:
                    await db.delete(node)
                entry["cleared"] = entry["sent"]
                self._save()

    # -- profiles ------------------------------------------------------------
    async def _profile(self, db: uplink.Uplink) -> None:
        now = self.relay.w.now()
        if now < self._profile_due:
            return
        unit = node_of(await db.get("phone/profile"))
        sha, profiles = unit.get("sha"), node_of(unit.get("profile"))
        if not isinstance(sha, str) or sha == self.state["profile"]:
            self._profile_due = now + _PROFILE_EVERY
            return
        for subject, profile in profiles.items():
            if valid_id(subject) and isinstance(profile, dict):
                write_json(self._folder(subject) / "profile.json", profile)
        self.state["profile"] = sha
        self._save()
        self._profile_due = now + _PROFILE_EVERY
