# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The tutor's ``card_edits``, applied right after the turn that asks for them.

The tutor edits on the learner's criticism or on its own initiative (prompt
rule 15). Each edit goes to the data-dir subject (``curriculum.card_ops``,
``card_split``: edit / add / remove / mnemonic / visual / split; ``card_prereq``,
``card_moves``: the structure ops prereq / requires / move / next of
``DOCS-contract-deck-edits.md``; an unmigrated subject on the repo deck is
refused) in a worker thread, guarded by the subject
store's lock, so it cannot clobber or be clobbered by a card generation's
commit. Not on the relay's build lane: generation holds that lock for
minutes, and the edit must land with the turn. Applied edits become
``notices`` lines on the turn's page message ("Card removed: <front>"),
with a parallel ``notice_kinds`` list (``tutor.codes.NOTICE_KIND``, same
index) the app paints a glyph from, which the transcript and the relay
projection keep; refused ones go to the
tutor in the next engine note. Removing (or splitting) the live card ends
the session (``next_card`` + ``stop``, as Next card does) and opens the
next card (after a split: its first part), whose first message carries the
notice; with no card left the session stops. In follow-up mode
(``follow_up``) it only stops: the card was done, and the learner was
asking about it, not studying on. A switch (deck-edits §2: ``prereq`` or
``requires`` of the live card, ``next``) opens its card, in a follow-up too;
after a ``prereq`` / ``requires`` switch the turn's ``card_done`` is dropped.
A rewrite of the live card reaches the
model from the card's next session (the prompt is per session). Undo: the Editor.
An ``app`` entry is no deck edit: it asks for a change to the app itself,
filed for the board with the learner's last message (``tutor.app_change``),
on any subject; its notice says it was requested, never that it is done.
``Engine`` mixes this in.
"""

from __future__ import annotations

import asyncio
from dataclasses import dataclass, field, replace
import logging
from typing import TYPE_CHECKING, Any, Final, NamedTuple

from tutor import app_change, card_requests, codes
from tutor.curriculum import card_moves, card_ops, card_prereq, card_split
from tutor.curriculum.errors import EDIT_REFUSED, RequestError

if TYPE_CHECKING:
    from collections.abc import Awaitable, Callable, Sequence

    from tutor import cards as cards_mod
    from tutor.card_requests import CardEdit
    from tutor.conversation import Conversation
    from tutor.curriculum.context import Context
    from tutor.curriculum.source import CardSource
    from tutor.done_refusal import Settled
    from tutor.models import TutorTurn
    from tutor.store import Store

_REFUSED: Final = (
    "card_edits refused (nothing changed; tell the learner briefly and do "
    "not retry the same edit): "
)
_logger = logging.getLogger(__name__)


class Notice(NamedTuple):
    """One applied edit as the chat shows it: the sentence and its kind."""

    text: str
    kind: str  # codes.NOTICE_KIND


class Leave(NamedTuple):
    """The session leaves the live card (deck-edits §2)."""

    notice: Notice  # carried onto the next session's first message
    to: str = ""  # the card to open; "": the next pick, skipping the live card
    hold: bool = False  # the live card now needs untaught cards: no card_done


@dataclass
class Applied:
    """What a turn's edits did."""

    notices: list[str] = field(default_factory=list)
    notice_kinds: list[str] = field(default_factory=list)  # same index
    refusals: list[str] = field(default_factory=list)
    leave: Leave | None = None  # the last edit that moves the session


def _leaving(notice: Notice, *, gone: bool) -> tuple[Notice, Leave | None]:
    return notice, Leave(notice) if gone else None


def _structure(
    ctx: Context,
    subject: str,
    live: str,
    edit: CardEdit,
    opens: Callable[[str], object],
) -> tuple[Notice, Leave | None]:
    """The structure ops (deck-edits §1): prereq, requires, move, next."""
    cid = edit.card or live
    if edit.op == "prereq":
        parts = [card_split.Part(p.front, p.back, p.source, p.quote) for p in edit.into]
        rec, ids = card_prereq.prereq(ctx, subject, cid, parts)
        notice = Notice(f"Prerequisites first ({len(ids)}): {rec.front}", codes.PREREQ)
        return notice, Leave(notice, ids[0], hold=True) if cid == live else None
    if edit.op == "requires":
        rec, gained = card_moves.set_requires(ctx, subject, cid, edit.ids)
        notice = Notice(f"Prerequisites set: {rec.front}", codes.REQUIRES)
        taught = ctx.fold().taught_ids(subject) if cid == live else set()
        owed = [g for g in gained if g not in taught] if cid == live else []
        return notice, Leave(notice, owed[0], hold=True) if owed else None
    if edit.op == "move":
        rec = card_moves.move(ctx, subject, cid, edit.topic, (edit.before, edit.after))
        return Notice(f"Card moved: {rec.front}", codes.MOVED), None
    # next: any other live card the pick can open now (else refused here)
    if not edit.card or edit.card == live:
        msg = "next needs a card other than the one being taught"
        raise RequestError(EDIT_REFUSED, msg)
    opens(edit.card)
    old = ctx.subjects.cards(subject)[live]
    notice = Notice(f"Left for later: {old.front}", codes.NEXT)
    return notice, Leave(notice, edit.card)


def _mnemonic(ctx: Context, subject: str, cid: str, text: str) -> Notice:
    rec = card_ops.mnemonic(ctx, subject, cid, text)
    if rec.mnemonic:
        return Notice(f"Mnemonic set: {rec.front}", codes.MNEMONIC_SET)
    return Notice(f"Mnemonic cleared: {rec.front}", codes.MNEMONIC_CLEARED)


def _drawn(turn: TutorTurn, edit: CardEdit) -> CardEdit:
    """A ``visual`` edit with the turn's drawing in it; any other as it is."""
    if edit.op != card_requests.VISUAL or edit.text == "none":
        return edit
    made = {"figure": turn.figure, "shader": turn.shader}
    return replace(edit, drawing={"side": edit.text or "back", **made})


def _visual(ctx: Context, subject: str, cid: str, edit: CardEdit) -> Notice:
    rec = card_ops.draw(ctx, subject, {cid: edit.drawing})[cid]
    if rec.visual:
        return Notice(f"Drawing set: {rec.front}", codes.VISUAL_SET)
    return Notice(f"Drawing cleared: {rec.front}", codes.VISUAL_CLEARED)


def _one(
    ctx: Context,
    subject: str,
    live: str,
    edit: CardEdit,
    opens: Callable[[str], object],
) -> tuple[Notice, Leave | None]:
    """Apply ``edit``; returns its notice and how it leaves the live card."""
    if ctx.subjects.meta(subject) is None:
        msg = f"{subject} still runs on the repo deck, which only kuhy edits by hand"
        raise RequestError(EDIT_REFUSED, msg)
    if edit.op in card_requests.STRUCTURE:
        return _structure(ctx, subject, live, edit, opens)
    cid = edit.card or live
    if edit.op == "remove":
        rec = card_ops.remove(ctx, subject, cid)
        return _leaving(
            Notice(f"Card removed: {rec.front}", codes.REMOVED), gone=cid == live
        )
    if edit.op == "add":
        topic = edit.topic or getattr(
            ctx.subjects.cards(subject).get(live), "module", ""
        )
        draft = card_ops.Draft(topic, edit.front, edit.back, edit.source, edit.quote)
        _, rec = card_ops.add(ctx, subject, draft)
        return Notice(f"Card added: {rec.front}", codes.ADDED), None
    if edit.op == "mnemonic":
        return _mnemonic(ctx, subject, cid, edit.text), None
    if edit.op == card_requests.VISUAL:
        return _visual(ctx, subject, cid, edit), None
    if edit.op == "split":  # the original is suspended: like a remove
        parts = [card_split.Part(p.front, p.back, p.source, p.quote) for p in edit.into]
        rec, ids = card_split.split(ctx, subject, cid, parts)
        notice = Notice(f"Card split into {len(ids)}: {rec.front}", codes.SPLIT)
        return _leaving(notice, gone=cid == live)
    change = card_ops.Rewrite(edit.front, edit.back, edit.source, edit.quote)
    rec = card_ops.rewrite(ctx, subject, cid, change)
    return Notice(f"Card updated: {rec.front}", codes.UPDATED), None


def _any_card(_cid: str) -> None:
    """No pick to ask (a caller with no session): every card opens."""


def apply_edits(
    ctx: Context,
    subject: str,
    live: str,
    edits: tuple[CardEdit, ...],
    opens: Callable[[str], object] = _any_card,
) -> Applied:
    """Every edit in order; a refused one changes nothing and is reported.

    ``opens(cid)`` raises ``ValueError`` when a ``next`` card cannot open now.
    """
    done, hold = Applied(), False
    for edit in edits:
        target = edit.card or (edit.topic if edit.op == "add" else live)
        try:
            notice, leave = _one(ctx, subject, live, edit, opens)
        except (ValueError, OSError, LookupError) as err:  # RequestError: a refusal
            why = getattr(err, "message", repr(err))
            _logger.warning("card edit %s %s refused: %s", edit.op, target, why)
            done.refusals.append(f"{edit.op} {target or live}: {why}")
            continue
        done.notices.append(notice.text)
        done.notice_kinds.append(notice.kind)
        if leave is not None:
            done.leave, hold = leave, hold or leave.hold
    if done.leave is not None and hold:  # a later next keeps the earlier hold
        done.leave = done.leave._replace(hold=True)
    return done


def kept_open(settled: Settled, leave: Leave | None) -> Settled:
    """``settled`` without its ``card_done`` when ``leave`` holds the live card."""
    if leave is None or not leave.hold or not settled.turn.card_done:
        return settled
    return replace(settled, turn=replace(settled.turn, card_done=False))


class EditFlow:
    """``_edit_cards`` after each model turn, ``_leave_removed`` after a reply."""

    if TYPE_CHECKING:
        store: Store
        source: CardSource
        card: cards_mod.Card | None
        _conv: Conversation | None
        _open: Callable[..., Awaitable[None]]
        close: Callable[[], Awaitable[None]]

        @property
        def ctx(self) -> Context:
            """The curriculum context (``CardFlow``)."""

    async def _edit_cards(
        self,
        conv: Conversation,
        turn: TutorTurn,
        message: dict[str, Any],
        carried: Sequence[Notice] = (),
    ) -> Leave | None:
        """Apply the turn's edits: notices on ``message``, refusals in the notes.

        ``carried``: notices from the session this one replaced. Returns how
        the session leaves the live card (None when it stays).
        """
        notices, gone = list(carried), None
        asks = [e for e in turn.card_edits if e.op == app_change.OP]
        deck = tuple(_drawn(turn, e) for e in turn.card_edits if e.op != app_change.OP)
        refused = [r for e in asks if (r := await self._app(conv, e, notices))]
        if refused:
            conv.notes.append(_REFUSED + "; ".join(refused))
        if deck:
            args = (self.ctx, self.source.subject, conv.card_id, deck)
            done = await asyncio.to_thread(apply_edits, *args, self._opens)
            notices += map(Notice, done.notices, done.notice_kinds, strict=True)
            if done.refusals:
                conv.notes.append(_REFUSED + "; ".join(done.refusals))
            gone = done.leave
        if notices:
            message["notices"] = [n.text for n in notices]
            message["notice_kinds"] = [n.kind for n in notices]
        return gone

    async def _app(self, conv: Conversation, edit: CardEdit, out: list[Notice]) -> str:
        """File one ``app`` request; its refusal ("" when filed, notice in ``out``)."""
        said = [m for m in conv.messages if m.get("role") == "learner"]
        try:
            ask = app_change.Ask(
                text=edit.text,
                reason=edit.reason,
                learner=str(said[-1].get("text", "")) if said else "",
                session=conv.session_id,
                subject=self.source.subject,
                card=conv.card_id,
            )
            text = await asyncio.to_thread(app_change.request, ask)
        except (RequestError, OSError) as err:
            why = getattr(err, "message", repr(err))
            _logger.warning("app request refused: %s", why)
            return f"app: {why}"
        out.append(Notice(text, codes.APP_CHANGE))
        return ""

    def _opens(self, cid: str) -> cards_mod.Card:
        """The explicit pick of ``cid``; the live card's module counts as started."""
        stem: str = getattr(getattr(self.card, "topic", None), "stem", "")
        return self.source.pick(cid, opened=stem)

    def _next_of(self, conv: Conversation, gone: Leave) -> cards_mod.Card:
        """The card a switch opens: ``gone.to``, else (or refused) the next pick."""
        if gone.to:
            try:
                return self._opens(gone.to)
            except ValueError as err:  # a race since the edit: the next pick then
                _logger.warning("switch to %s refused: %s", gone.to, err)
        return self.source.pick(None, skip=conv.card_id)

    async def _leave_removed(
        self, conv: Conversation, gone: Leave | None, device: str
    ) -> None:
        """The session leaves the live card (``gone``): open the next card, or stop.

        No card left: the session stops and the pick's error is raised.
        """
        if gone is None:
            return
        sid = conv.session_id
        if conv.follow_up and not gone.to:  # a done card: no next card is pushed
            self.store.log(sid, {"type": "stop"})
            await self.close()
            self._conv, self.card = None, None
            return
        try:
            nxt = self._next_of(conv, gone)
        except ValueError as err:
            _logger.warning("removed the live card; no next card: %s", err)
            self.store.log(sid, {"type": "stop"})
            await self.close()
            self._conv, self.card = None, None
            # The reply fails with the pick's refusal (no_card_left: the next
            # step, e.g. "Review <module>"); the notice is on the session's
            # last message, which stays on screen.
            raise
        self.store.log(sid, {"type": "next_card", "card": nxt.id})
        self.store.log(sid, {"type": "stop"})
        await self._open(self.source, nxt.id, device, [gone.notice])
