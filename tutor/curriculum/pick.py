# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The module gate and the next-card pick (``DOCS-contract-curriculum.md`` §6).

The module gate (kuhy, 2026-11-22; no daily cap, no waiting): the first card
of a module with no taught card opens only once every earlier module is
fully taught with each card reviewed, and no card of the subject is due.
Due cards never block a module already started. The refusal lists the
exact cards that block (``gate_cards``), which the app reviews; a card read
without Claude blocks until Claude has checked it (``unchecked``, spec Q11;
the refusal names those apart, ``gate_unchecked``). Under C3 the guard's unit
order beats the plan order (:func:`unit_order_wins`), for a card's required
cards too (:func:`_open`).

The retained gate (``View.retained``, :mod:`tutor.curriculum.retained`) holds
every new card, started module or not: any subject's due card (a finished
subject's first) is reviewed first. Its cards lead ``gate_cards`` as
``subject/card`` keys.

A module that waits for another subject (``Module.waiting``) but stays
open by the grandfather rule (a taught card) reviews its taught cards and
opens no new one. Its untaught cards hold no later module either.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import TYPE_CHECKING, Final

from tutor import gating
from tutor.curriculum.errors import UNKNOWN_CARD, RequestError
from tutor.curriculum.no_card import (
    Held,
    due_in_subject,
    due_now,
    locked,
    no_card_left,
    retained_left,
    unchecked_of,
)
from tutor.curriculum.retained import NOT_HELD
from tutor.curriculum.rules import OPEN, counted, reviewed, unlocked

if TYPE_CHECKING:
    from collections.abc import Iterator

    from tutor.curriculum.fold import Fold
    from tutor.curriculum.records import CardRec, Module
    from tutor.curriculum.rules import View


def _open(view: View, card: CardRec, fold: Fold) -> bool:
    """Not suspended and every required card taught or waived (``gating``).

    A prerequisite the tutor may not teach now cannot hold a card shut
    (:func:`unit_order_wins`, for cards): its unit comes later in the guard's
    order than this card's, and the card would never open.
    """
    taught = fold.taught_ids(view.subject)
    return not card.suspended and not gating.missing(card, taught, view.waived)


@dataclass(frozen=True)
class Gate:
    """What stands before a new module (or the end of the plan).

    ``blocker``: the first earlier module with a taught card not yet
    reviewed; ``cards``: every such card plus the subject's cards due now
    (plan order, no repeats); ``writing``: an earlier module's cards are
    being generated; ``untaught``: an earlier open module still has an
    untaught card (never one C3 refuses, :func:`unit_order_wins`).
    """

    blocker: Module | None
    cards: list[str]
    writing: bool
    untaught: bool

    @property
    def clear(self) -> bool:
        """Nothing to review and nothing being written."""
        return not self.cards and not self.writing


_NO_GATE: Final = Gate(None, [], writing=False, untaught=False)


def started(view: View, fold: Fold, module_id: str) -> bool:
    """Some card of the module (counted or not) was ever taught."""
    taught = fold.taught_ids(view.subject)
    return any(cid in taught for cid, _ in view.module_cards(module_id))


def unit_order_wins(view: View, module: Module) -> bool:
    """Whether the gate overlooks the untaught cards of the earlier ``module``.

    True for a module C3 refuses now (``View.refused``): the tutor may not
    teach it, so it cannot be what keeps a later, teachable module shut. The
    guard's unit order starts at a module that is not the plan's first;
    without this the two gates shut that module for good. Its taught cards
    gate as before (unreviewed and due ones stay in ``Gate.cards``), and an
    ungated subject refuses nothing, so it keeps the plan order.
    """
    return module.id in view.refused


def gate(view: View, fold: Fold, now_ms: int, before: str | None = None) -> Gate:
    """The gate before module ``before`` (None: after the last module)."""
    blocker, cards, writing, owes = None, [], False, False
    for module in view.plan.modules:
        if module.id == before:
            break
        if module.status == "generating":
            writing = True
            continue
        if module.status not in OPEN or not unlocked(view, module, fold):
            continue
        mine = counted(view, module.id, fold)
        later = unit_order_wins(view, module) or bool(module.waiting)
        owed = not later and any(not s.taught for _, s in mine)
        owes = owes or owed
        # An unchecked card (read without Claude) holds it too, reviewed or not.
        unpassed = [
            cid for cid, s in mine if s.taught and (not reviewed(s) or s.unchecked)
        ]
        if unpassed and blocker is None:
            blocker = module
        cards += unpassed
    cards += [cid for cid in due_now(view, fold, now_ms) if cid not in cards]
    return Gate(blocker, cards, writing, owes)


def teachable(view: View, fold: Fold) -> Iterator[Module]:
    """Modules a session may teach in: open, unlocked, not refused, ``view.only``."""
    for module in view.plan.modules:
        other = bool(view.only) and module.id != view.only
        held = other or module.status not in OPEN or module.id in view.refused
        if not held and unlocked(view, module, fold):
            yield module


def untaught(view: View, fold: Fold, skip: str = "") -> Iterator[tuple[str, Module]]:
    """The untaught cards a session may open (never ``skip``), gate aside: read mode."""
    taught = fold.taught_ids(view.subject)
    for module in teachable(view, fold):
        if module.waiting:
            continue  # its taught cards only: ``needs`` first
        for cid, card in view.module_cards(module.id):
            flagged = fold.card(view.subject, cid).flagged(card.rev)
            fresh = cid not in taught and cid != skip
            if fresh and not flagged and _open(view, card, fold):
                yield cid, module


def _first(view: View, fold: Fold, skip: str, now_ms: int) -> tuple[str, Module] | None:
    found = next(untaught(view, fold, skip), None)
    if found is None:
        return None
    cid, module = found
    ahead = None
    if not started(view, fold, module.id):
        ahead = gate(view, fold, now_ms, before=module.id)
        if ahead.untaught and skip and not ahead.cards:
            # Next skipped a module's last card: offer it again
            # rather than jump to the next module.
            return _first(view, fold, "", now_ms)
    if view.retained.held or (ahead is not None and not ahead.clear):
        raise _no_card(view, fold, now_ms, ahead or _NO_GATE, retained=True)
    return cid, module


def _due_at(view: View, fold: Fold) -> int | None:
    """The earliest review due among the subject's counted cards."""
    states = [
        s.fsrs_state() for m in view.plan.modules for _, s in counted(view, m.id, fold)
    ]
    dues = [state["due"] for state in states if state is not None]
    return min(dues) if dues else None


def _no_card(
    view: View,
    fold: Fold,
    now_ms: int,
    ahead: Gate | None = None,
    *,
    retained: bool = False,
) -> RequestError:
    """``no_card_left`` with the subject's title, its next step and its gate.

    ``retained``: a new card was there, so the retained gate holds it too.
    """
    ahead = ahead or gate(view, fold, now_ms)
    held = view.retained.besides(view.subject, ahead.cards) if retained else NOT_HELD
    if held.held:
        count, writing = len(held.cards), ahead.writing
        err = retained_left(view.title, count, held.due_at, writing=writing)
    else:
        err = no_card_left(
            view.title,
            module=ahead.blocker,
            due_at=_due_at(view, fold),
            writing=ahead.writing,
            now_ms=now_ms,
        )
    err.extra["subject_id"] = view.subject
    err.extra["due_in_subject"] = due_in_subject(view, fold, now_ms)
    err.extra["gate_cards"] = [*held.cards, *ahead.cards]
    err.extra["gate_unchecked"] = unchecked_of(view, fold, ahead.cards)
    return err


def _to_unlock(view: View, module: Module, fold: Fold) -> Module | None:
    """The required module to review before ``module`` opens, if there is one.

    The first (plan order) not yet mastered, when it is ``ready``; None when
    the plan is unapproved, ``module`` is already unlocked or the blocker
    is not reviewable yet.
    """
    if view.plan.status != "approved" or unlocked(view, module, fold):
        return None
    need = next(
        (
            m
            for m in view.plan.modules
            if m.id in module.requires and m.status != "mastered"
        ),
        None,
    )
    return need if need is not None and need.status == "ready" else None


def explicit(
    view: View, fold: Fold, card_id: str, now_ms: int, opened: str = ""
) -> tuple[str, Module]:
    """``card_id`` and its module, if it can be taught now.

    ``opened``: the live session's module, which counts as started, so a
    tutor's switch inside it never trips the module gate
    (``DOCS-contract-deck-edits.md`` §2). Any non-empty ``opened`` (a switch
    inside a live session) also skips the retained hold, which applies when
    a session starts.
    """
    card = view.cards.get(card_id)
    if card is None:
        msg = f"unknown card {card_id!r} in {view.subject}"
        raise RequestError(UNKNOWN_CARD, msg)
    module = view.plan.module(card.module)
    if module is None:
        raise locked(
            view.title, card_id, subject=view.subject, module=None, held=Held()
        )
    ready = module.status in OPEN and unlocked(view, module, fold)
    if not ready or not _open(view, card, fold):
        need = _to_unlock(view, module, fold)
        raise locked(
            view.title, card_id, subject=view.subject, module=module, held=Held(need)
        )
    fresh = card_id not in fold.taught_ids(view.subject)
    if fresh and module.waiting:  # another subject first (``needs``)
        raise locked(
            view.title, card_id, subject=view.subject, module=module, held=Held()
        )
    # C3 gates a card's FIRST teaching only, before the gate: a review opens
    # nothing. A taught card (re-teach, struggle help) is always revisitable.
    if fresh and module.id in view.refused:
        raise _no_card(view, fold, now_ms)
    # Re-teaching is free; a tutor's switch inside a live session (``opened``)
    # is never held by the retained gate, which applies when a session starts.
    hold = view.retained if fresh and not opened else NOT_HELD
    begun = module.id == opened or started(view, fold, module.id)
    ahead = None if begun else gate(view, fold, now_ms, module.id)
    hold = hold.besides(view.subject, ahead.cards if ahead else ())
    shut = ahead is not None and bool(ahead.cards or ahead.writing or ahead.untaught)
    if shut or hold.held:
        ahead = ahead or _NO_GATE
        due = hold.due_at if hold.held else _due_at(view, fold)
        unchecked = unchecked_of(view, fold, ahead.cards)
        cards = [*hold.cards, *ahead.cards]
        raise locked(
            view.title,
            card_id,
            subject=view.subject,
            module=module,
            held=Held(ahead.blocker, cards, due, unchecked, len(hold.cards)),
        )
    return card_id, module


def pick(
    view: View, fold: Fold, card_id: str | None, now_ms: int, skip: str = ""
) -> str:
    """The card a session teaches: ``card_id`` if open, else the next one.

    ``skip`` (no ``card_id``): never that card (Next card leaves it).

    Raises ``unknown_card``, ``locked`` or ``no_card_left`` (the module
    gate among them; also for an untaught card of a ``view.refused`` module,
    C3). Re-teaching a taught card is free, in any module.
    """
    if card_id:
        return explicit(view, fold, card_id, now_ms)[0]
    found = _first(view, fold, skip, now_ms)
    if found is None:
        raise _no_card(view, fold, now_ms)
    return found[0]
