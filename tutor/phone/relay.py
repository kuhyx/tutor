# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The normal relay on the phone: same lanes and publisher, a local database.

Left out, as they need the PC or would touch its tree: the Firebase request
stream, log wake, feedback drain, phone check, card repair, flags,
post-mortems, the read-ahead stock, Anki and the ledger's carry-over.
Presence beats only into the local tree, so the app sees "online" as usual.
"""

from __future__ import annotations

import json
import logging
from typing import TYPE_CHECKING, Any, Final

from tutor.codes import HANDOVER, NEEDS_PC
from tutor.relay import protocol
from tutor.relay.errors import RequestError
from tutor.relay.inbox import Inbox
from tutor.relay.lanes import Server
from tutor.relay.presence import Presence
from tutor.relay.protocol import BUILD, CHAT
from tutor.relay.worker import Relay

if TYPE_CHECKING:
    from collections.abc import Callable
    from pathlib import Path

    from tutor.engine import Engine
    from tutor.phone.local_only import LocalOnly
    from tutor.relay.context import RequestContext
    from tutor.relay.phases import PhaseSink

# Drill picks would become paid minutes on the PC from the phone alone.
_PC_ONLY: Final = ("anki_", "drill_", "focus_", "sql_", "lc_", "practice_", "rework_")
PC_KINDS: Final = frozenset(
    k for k in protocol.KINDS if k.startswith(_PC_ONLY) or k == "mock"
)
_logger = logging.getLogger(__name__)


def handed_over(path: Path) -> bool:
    """Whether the transcript at ``path`` was given to the PC."""
    if not path.is_file():
        return False
    for line in path.read_text(encoding="utf-8").splitlines():
        if f'"{HANDOVER}"' not in line:
            continue
        try:
            event = json.loads(line)
        except ValueError as err:  # cut short by a kill
            _logger.warning("%s: a line is not JSON: %s", path.name, err)
            continue
        if isinstance(event, dict) and event.get("type") == HANDOVER:
            return True
    return False


class PhoneServer(Server):
    """A :class:`Server` that says plainly what only the PC can do."""

    async def _call(self, ctx: RequestContext) -> dict[str, Any]:
        """Refuse the PC's kinds and a session the PC has; else as usual."""
        if ctx.request.kind in PC_KINDS:
            msg = "This needs the PC: it uses files or programs that are only there."
            raise RequestError(msg, code="bad_request", extra={"reason": NEEDS_PC})
        if ctx.body.get("free"):
            msg = "Free-model chats need the PC: the phone does not offer them."
            raise RequestError(msg, code="bad_request", extra={"reason": NEEDS_PC})
        if ctx.request.kind in ("session_resume", "follow_up_open"):
            sid = str(ctx.body.get("session") or "")
            if handed_over(self.w.publisher.sessions_dir / f"{sid}.jsonl"):
                msg = "This session goes on on the PC. Start a new one here."
                raise RequestError(msg, code="not_live", extra={"reason": HANDOVER})
        return await super()._call(ctx)


class PhoneRelay(Relay):
    """The relay's tasks that make sense on the phone."""

    def __init__(
        self,
        engine: Engine,
        db: LocalOnly,
        sink: PhaseSink,
        now: Callable[[], float],
    ) -> None:
        """Wire the parts as the PC's relay does, with the phone's server."""
        super().__init__(engine, db, sink, now)
        self.server = PhoneServer(self.w, self.curriculum)
        self.inbox = Inbox(self.w, self.server)
        self.presence = Presence(self.w, self.server.current)

    async def _startup(self) -> None:
        """Fill the local tree from the phone's files; there is nothing to retry."""
        await self.w.publisher.startup(force=True)
        await self.curriculum.startup()
        await self.w.publisher.live()
        await self.w.publisher.stats()

    async def _main(self) -> None:
        await self._startup()
        self._spawn(self.presence.run(), "presence")
        self._spawn(self.inbox.tick(), "tick")
        self._spawn(self.inbox.lane(CHAT), "chat")
        self._spawn(self.inbox.lane(BUILD), "build")
        self._spawn(self._refresh(), "refresh")
        self._spawn(self.curriculum.generate_forever(), "generate")
        self.ready.set()

    def start(self) -> None:
        """Begin; Anki and the carry-over stay on the PC."""
        self._spawn(self._main(), "main")

    async def hand_over(self) -> str | None:
        """Mark the live session as the PC's and drop it; its id, if any.

        Raises:
            RequestError: A reply is still in flight.
        """
        if not self.inbox.idle():
            msg = "a reply is in flight"
            raise RequestError(msg, code="session_live", retry=True)
        engine = self.w.engine
        sid = engine.session_id
        if not sid:
            return None
        engine.store.log(sid, {"type": HANDOVER, "t": engine.time()})
        await engine.leave()
        await self.w.publisher.live()
        return sid
