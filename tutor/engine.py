# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The session engine: model turns in, clock / credit / store / media wired up.

Every event reaches the engagement clock as it happens; the model supplies only
``low_effort`` and check grades. Each released minute is credited (``unit_credit``)
and claimed once the ledger reads it back. Card end, Next, Stop: ``cardflow``.
"""

from __future__ import annotations

import asyncio
import time
from typing import TYPE_CHECKING, Any
import uuid

from tutor import cards as cards_mod
from tutor import follow_up, gating, media, resume, struggle, unit_credit
from tutor.cardflow import CardFlow
from tutor.curriculum import phase_gate
from tutor.curriculum.source import CardSource, source_for
from tutor.delivery import DESKTOP, Delivery, learner_message
from tutor.done_refusal import Live, settle
from tutor.edit_flow import EditFlow, Leave, Notice, kept_open
from tutor.follow_up import FollowUpFlow
from tutor.local_session import tutor_session
from tutor.prompt import for_source, turn_prompt
from tutor.store import Store
from tutor.upkeep import Upkeep

if TYPE_CHECKING:
    from collections.abc import Callable, Sequence
    from pathlib import Path

    from tutor.clock import BlockReady
    from tutor.conversation import Conversation
    from tutor.session import TutorSession


class Engine(CardFlow, EditFlow, FollowUpFlow, Upkeep):
    """One study session at a time, for one learner."""

    def __init__(
        self,
        *,
        store: Store | None = None,
        now: Callable[[], float] = time.time,
        credit_fn: Callable[[list[BlockReady], str], list[dict[str, Any]]]
        | None = None,
        session_factory: Callable[[str], TutorSession] | None = None,
        simulated_time: bool = False,
    ) -> None:
        """Wire the collaborators; ``simulated_time`` lets a driver skip ahead."""
        self.store = store or Store()
        self._now = now
        self._credit = credit_fn or self._pay
        self._factory = session_factory or tutor_session  # local during an outage
        self.simulated = simulated_time
        self._offset = 0.0
        self._lock = asyncio.Lock()
        self.source: CardSource = source_for(self.store, self.ctx)
        self.card: cards_mod.Card | None = None
        self._minutes = ("", 0)  # (local day, ledger total that day)
        self._session: TutorSession | None = None
        self._conv: Conversation | None = None

    @property
    def session_id(self) -> str:
        """The live session's id, or ``""`` before the first start."""
        return self._conv.session_id if self._conv else ""

    @property
    def messages(self) -> list[dict[str, Any]]:
        """The page messages of the live session, oldest first."""
        return self._conv.messages if self._conv else []

    @property
    def session_cards(self) -> list[str]:
        """The live session's card ids in the order they were shown."""
        return self._conv.cards if self._conv else []

    @property
    def receipts(self) -> list[dict[str, Any]]:
        """One row per credit attempt of the live session."""
        return self._conv.receipts if self._conv else []

    def time(self) -> float:
        """The engine's clock (wall time plus any simulated skip)."""
        return self._now() + self._offset

    def cards(self) -> list[dict[str, Any]]:
        """Every card, done or not, and what still locks it (``gating``)."""
        return gating.listing(self.deck, self.source.done(), self.source.waived())

    async def start(
        self,
        card_id: str | None = None,
        subject: str | None = None,
        *,
        device: str = DESKTOP,
        struggling: bool = False,  # help on a taught card (``tutor.struggle``)
        notices: Sequence[Notice] = (),
    ) -> dict[str, Any]:
        """Begin a session on ``card_id`` (default: the subject's next card).

        ``subject`` switches the subject first, ``device`` is where it opened,
        ``notices`` go on its first turn.
        An unknown or locked card, or the daily new-card cap, raises
        ``ValueError`` (``RequestError``) before the live session is touched.
        """
        async with self._lock:
            src = self._source_for(subject)
            await self._open(src, card_id, device, notices, struggling=struggling)
        return self.state()

    async def _open(
        self,
        src: CardSource,
        card_id: str | None,
        device: str,
        notices: Sequence[Notice] = (),
        *,
        struggling: bool = False,
    ) -> None:
        """Start a session on ``src`` (lock held); ``notices`` go on its first turn."""
        # Raises before anything changes.
        card, brief = struggle.open_card(src, card_id, struggling=struggling)
        self.source = src
        if self._session is not None:
            await self._session.close()
        self.card = card
        sid = f"{time.strftime('%Y%m%d-%H%M%S')}-{uuid.uuid4().hex[:4]}"
        self._conv, start = self._opening(sid, card.id, src.subject)
        self._session = self._factory(self._prompt(card, brief))
        start["subject"] = self.source.subject
        self.store.log(
            self.session_id, start | struggle.tag(brief) | {"device": device}
        )
        opening = Delivery(device=device)
        await self._turn(
            "Begin the session.", learner_text=None, via=opening, notices=notices
        )

    def resume_path(self, path: Path) -> bool:
        """Resume ``path``; the model starts primed on next reply (``False``: none)."""
        state = resume.replay(path)
        conv = state.conversation if state else None
        src = self._resume_source(path)
        card = next((c for c in src.cards() if conv and c.id == conv.card_id), None)
        if state is None or conv is None or card is None or conv.stopped:
            return False
        if state.phone and state.phone.teaching:
            return False
        if phase_gate.refuses(src, card.id):  # C3: never taught now
            return False
        self.source, self.card, self._conv = src, card, conv
        # max: backfill_today may already have paid more than these receipts saw.
        paid = unit_credit.minutes_today(conv.receipts)
        self._set_today(max(self.minutes_today, paid))
        brief = struggle.resumed(src, card.id, path)  # a struggle session stays one
        self._session = self._factory(self._prompt(card, brief))
        conv.resumed.note = resume.primer(conv.messages)
        # Only a reply in flight is excused; replay reads the logged pending_at.
        conv.clock.server_restarted(self.time(), pending_at=state.pending_at)
        resumed = {"type": "resume", "t": self.time(), "pending_at": state.pending_at}
        self.store.log(self.session_id, resumed)
        # Top-up: minutes no row paid yet; a span's entry id is deterministic,
        # so a retry rewrites the same row and never doubles.
        self._record(state.unrecorded)
        return True

    async def reply(
        self,
        text: str,
        advance_s: float = 0.0,
        msg_id: str = "",
        via: Delivery | None = None,
    ) -> dict[str, Any]:
        """The learner answers; returns the new state (a resent ``msg_id``: no-op).

        ``via``: Send press, relay receipt, device (``tutor.delivery``).
        """
        via = via or Delivery()
        async with self._lock:
            _, conv, _ = self._live()
            if msg_id and msg_id == conv.resumed.answered_id:
                return self.state()
            phase_gate.refuse_live(self.source, conv.card_id)
            if self.simulated:
                self._offset += max(0.0, advance_s)
            follow_up.enter(conv)
            gone = await self._turn(text, learner_text=text, msg_id=msg_id, via=via)
            conv.resumed.answered_id = msg_id
            await self._leave_removed(conv, gone, via.device)
        return self.state()

    async def close(self) -> None:
        """Stop the model process."""
        if self._session is not None:
            await self._session.close()
            self._session = None

    async def leave(self) -> None:
        """Forget the live session without ending it (the phone hands it over)."""
        await self.close()
        self._conv = self.card = None

    def _prompt(self, card: cards_mod.Card, brief: struggle.Brief | None = None) -> str:
        """The subject's system prompt for ``card`` (``brief``: struggle help)."""
        return for_source(self.source, card, brief)

    def _live(self) -> tuple[TutorSession, Conversation, cards_mod.Card]:
        """The running session, or RuntimeError before any start."""
        if self._session is None or self._conv is None or self.card is None:
            msg = "no session started"
            raise RuntimeError(msg)
        return self._session, self._conv, self.card

    async def _turn(
        self,
        prompt_text: str,
        *,
        learner_text: str | None,
        msg_id: str = "",
        via: Delivery | None = None,
        notices: Sequence[Notice] = (),
    ) -> Leave | None:
        """One model turn; returns how its edits leave the live card (None: stay).

        A switch that holds the live card (a ``prereq`` / ``requires``) drops
        the turn's ``card_done``: the card is left untaught.
        """
        session, conv = self._live()[:2]
        resume.reprime(conv, session.restarts)
        via = via or Delivery()
        t_learner = via.learner_at(self.time())
        asked = turn_prompt(conv, prompt_text, learner_text, via.device)
        if learner_text is not None:
            self.store.log(
                self.session_id,
                {"type": "learner", "text": learner_text, "note": asked.note}
                | {"t": t_learner, "msg_id": msg_id, "device": via.device}
                | follow_up.tag(conv),
            )
        # A refused card_done is rewritten before media and the clock stamp.
        live = Live(self.source, self._live()[2], conv, self.store)
        settled = await settle(session, live, asked.text, tap=asked.tap)
        # Only now: a failed ask leaves no learner bubble (the page keeps the
        # text for a retry) and keeps the notes and primer for that retry.
        conv.notes, conv.resumed.note = [], ""
        if learner_text is not None:
            conv.messages.append(learner_message(learner_text, via.device))
        message = media.page_message(settled.turn)
        if settled.trace:  # display only: never sent back (resume.primer)
            message["trace"] = settled.trace
        gone = await self._edit_cards(conv, settled.turn, message, notices)
        settled = kept_open(settled, gone)
        await media.attach(media.Turn(session, conv, self.store), settled.turn, message)
        # Stamped when the final message (after any image check) is ready, so
        # the check's model call never eats into the learner's reply window.
        t_tutor = self.time()
        if learner_text is not None:
            conv.clock.user_reply(
                t_learner, learner_text, low_effort=settled.turn.low_effort
            )
        conv.clock.tutor_message(t_tutor)
        self._apply(settled, t_tutor, message, tap=asked.tap)
        return gone
