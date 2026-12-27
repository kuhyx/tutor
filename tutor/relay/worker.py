# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The relay's tasks around one Engine: start, run, drain, stop.

Hosted either inside the web server's process (``hosting``) or alone
(``python -m tutor worker``); in both there is exactly one Engine. Startup
never fails the host: if RTDB is unreachable it keeps retrying in the
background while the HTTP server works on.
"""

from __future__ import annotations

import asyncio
import contextlib
import logging
from typing import TYPE_CHECKING, Final

from crdt_sync import E2eLockedError

from tutor import anki_watch, carry, leftover
from tutor.relay import config, e2e, feedback_drain, sse
from tutor.relay.config import device_id, seal
from tutor.relay.context import Wiring
from tutor.relay.curriculum_sync import CurriculumSync
from tutor.relay.done import DoneMap
from tutor.relay.flag_task import FlagWork
from tutor.relay.inbox import Inbox
from tutor.relay.lanes import Server
from tutor.relay.log_wake import LogWake
from tutor.relay.phone_check import PhoneCheck
from tutor.relay.postmortem_task import PostmortemWork
from tutor.relay.pregen_task import PregenWork
from tutor.relay.phone_intake import PhoneIntake
from tutor.relay.presence import Presence
from tutor.relay.projection import Publisher
from tutor.relay.protocol import BUILD, CHAT
from tutor.relay.redraft_task import CardWork
from tutor.relay.rtdb import RtdbError

if TYPE_CHECKING:
    from collections.abc import AsyncIterator, Callable, Coroutine

    from tutor.engine import Engine
    from tutor.relay.phases import PhaseSink
    from tutor.relay.rtdb import Rtdb

META: Final = {"schema": 1, "min_client": e2e.MIN_CLIENT}
REFRESH_S: Final = 30.0
STATS_EVERY: Final = 10  # refreshes (5 min)
CURRICULUM_EVERY: Final = 2  # refreshes (1 min)
RETRY_S: Final = (5.0, 15.0, 60.0)
DRAIN_S: Final = 80.0  # inside systemd's 90 s stop timeout
_logger = logging.getLogger(__name__)


class Relay:
    """Every relay task for one engine; :meth:`start` returns at once."""

    def __init__(
        self,
        engine: Engine,
        rtdb: Rtdb,
        sink: PhaseSink,
        now: Callable[[], float],
        secret: Callable[[], str] | None = None,
    ) -> None:
        """Wire the parts; nothing touches the network yet.

        An ``rtdb`` without a sealer is unlocked first (``secret`` is read on
        every attempt, so fixing the password file needs no restart).
        """
        self._secret = secret or self._passphrase
        root = engine.store.root
        done = DoneMap(root / "requests_done.jsonl", now())
        publisher = Publisher(rtdb, engine, done)
        self.w = Wiring(rtdb, engine, publisher, done, sink, device_id(root), now)
        self.curriculum = CurriculumSync(self.w)
        self.phone = PhoneCheck(self.w)
        self.intake = PhoneIntake(self.w)
        self.server = Server(self.w, self.curriculum, self.phone.poke)
        self.server.before_resume = self.intake.before_resume
        self.inbox = Inbox(self.w, self.server)
        self.presence = Presence(self.w, self.server.current)
        self.ready = asyncio.Event()
        self._tasks: list[asyncio.Task[None]] = []

    @staticmethod
    def _passphrase() -> str:
        """Looked up per call (never bound at import): tests replace it."""
        return config.passphrase()

    def _spawn(self, coro: Coroutine[object, object, None], name: str) -> None:
        task = asyncio.create_task(coro, name=f"relay-{name}")
        task.add_done_callback(_report)
        self._tasks.append(task)

    async def _startup(self) -> None:
        """Announce the schema and re-publish stale sessions, retrying until done."""
        attempt = 0
        while True:
            try:
                if self.w.rtdb.sealer is None:
                    await seal(self.w.rtdb, self._secret())
                await e2e.migrate(self.w.rtdb)
                await self.w.rtdb.put("meta", META)
                count = await self.w.publisher.startup()
                await self.curriculum.startup()
            except (RtdbError, E2eLockedError) as err:
                delay = RETRY_S[min(attempt, len(RETRY_S) - 1)]
                attempt += 1
                _logger.warning("relay startup failed (%s); retry in %.0fs", err, delay)
                await asyncio.sleep(delay)
                continue
            if sid := self.w.engine.session_id:  # nothing is in flight yet
                self.server.stale_busy.add(sid)
            await self.server.sweep_busy()
            _logger.warning(
                "relay up as worker %s; %d session(s) re-published",
                self.w.worker,
                count,
            )
            return

    async def _main(self) -> None:
        await self._startup()
        self._spawn(self.presence.run(), "presence")
        self._spawn(self.inbox.watch(), "watch")
        # Another device's review syncs at once (the 60 s tick is the fallback).
        wake = LogWake(self.w.worker, self.curriculum.sync)
        self._spawn(wake.run(sse.listen(self.w.rtdb, "log")), "logwake")
        self._spawn(self.intake.run(), "intake")
        taught = LogWake(self.w.worker, self.intake.sync)
        self._spawn(taught.run(sse.listen(self.w.rtdb, "phone")), "phonewake")
        self._spawn(self.inbox.tick(), "tick")
        self._spawn(self.inbox.lane(CHAT), "chat")
        self._spawn(self.inbox.lane(BUILD), "build")
        self._spawn(feedback_drain.run(self.w), "feedback")
        self._spawn(self.phone.run(), "phone")
        self._spawn(self._refresh(), "refresh")
        self._spawn(self.curriculum.generate_forever(), "generate")
        work = CardWork(self.w, self.curriculum, self.server.current)
        self._spawn(work.run(), "cards")
        flags = FlagWork(self.w, self.curriculum, work.busy)  # fix flagged cards
        self._spawn(flags.run(), "flags")
        autopsy = PostmortemWork(self.w, self.curriculum, work.busy)
        self._spawn(autopsy.run(), "postmortem")
        stock = PregenWork(self.w, self.curriculum, work.busy)  # read mode's cards
        self._spawn(stock.run(), "pregen")
        self.ready.set()

    async def _refresh(self) -> None:
        """Pick up web-page turns and stats changes the relay did not cause."""
        rounds = 0
        while True:
            await asyncio.sleep(REFRESH_S)
            rounds += 1
            try:
                await self.w.publisher.refresh()
                await self.server.sweep_busy()
                if rounds % CURRICULUM_EVERY == 0:
                    await self.curriculum.sync()
                if rounds % STATS_EVERY == 0:
                    await self.w.publisher.stats()
            except RtdbError as err:
                _logger.warning("projection refresh failed: %s", err)

    def start(self) -> None:
        """Begin (startup retries in the background).

        Anki credit and today's carry-over run beside, not after, the RTDB
        startup: they must not wait on Firebase being reachable.
        """
        self._spawn(self._main(), "main")
        self._spawn(anki_watch.watch(), "anki")
        self._spawn(self._carry(), "carry")

    async def _carry(self) -> None:
        """Pay every day's leftover, then spend today's carry-over, at startup.

        Without waiting on RTDB. Leftover first: a past day's back-pay counts
        today, and what passes today's quota is banked.
        """
        sessions = self.w.engine.store.root / "sessions"
        await asyncio.to_thread(leftover.pay, sessions, now=self.w.now(), days=None)
        await asyncio.to_thread(carry.spend, now=self.w.now())

    async def stop(self, grace: float = DRAIN_S) -> None:
        """Claim nothing new, let a request in flight finish, then leave."""
        self.inbox.draining = True
        waited = 0.0
        while not self.inbox.idle() and waited < grace:
            await asyncio.sleep(0.5)
            waited += 0.5
        for task in self._tasks:
            task.cancel()
        await asyncio.gather(*self._tasks, return_exceptions=True)
        if self.ready.is_set():
            try:
                await self.presence.leave()
            except RtdbError as err:
                _logger.warning("could not remove presence: %s", err)
        await self.w.rtdb.aclose()


def _report(task: asyncio.Task[None]) -> None:
    """A relay task that died (not cancelled) is logged loudly."""
    if task.cancelled():
        return
    if (err := task.exception()) is not None:
        _logger.error("relay task %s died", task.get_name(), exc_info=err)


@contextlib.asynccontextmanager
async def running(relay: Relay) -> AsyncIterator[Relay]:
    """Run ``relay`` for the duration of the block."""
    relay.start()
    try:
        yield relay
    finally:
        await relay.stop()
