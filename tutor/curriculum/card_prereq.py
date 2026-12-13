# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The ``prereq`` card edit: 1-4 new cards a card needs first (deck-edits §1).

Atomic like a split (``card_split``): every new card passes ``add``'s seven
card rules (``card_edit.check_rules``) and is quoted by code from its page
first (an empty ``source`` means the card's own page), then, under one lock,
the new cards are staged right BEFORE the card (it and the later cards of
its module move down), the card's ``requires`` gains them, every deck rule
and every new card's excerpt check run, and the subject is committed once.
Any refusal (``edit_refused``) leaves the subject untouched.

The new cards get NEW ids, ``origin: edited``, the card's module and
``requires`` and the mark ``{"added": ms, "prereq_for": card}`` (one ``ms``
per edit): the Editor's Remove of any of them undoes the whole edit
(:func:`remove_edit`).
"""

from __future__ import annotations

from typing import TYPE_CHECKING, Final

from tutor.curriculum import card_edit, card_ops, card_split
from tutor.curriculum.card_edit import new_id
from tutor.curriculum.subject_store import LOCK, Change

if TYPE_CHECKING:
    from collections.abc import Sequence

    from tutor.curriculum.context import Context
    from tutor.curriculum.records import CardRec, Module

MAX_PREREQS: Final = 4
PREREQ_FOR: Final = "prereq_for"  # a new card's ``tutor`` mark: the card it serves


def _judged(ctx: Context, subject: str, module: str, new: list[CardRec]) -> None:
    """Each new card against the seven card rules, as ``add`` does."""
    for rec in new:
        body = {"subject": subject, "module": module, "card": None}
        card_edit.check_rules(ctx, body, {"front": rec.front, "back": rec.back})


def _stage(
    found: dict[str, CardRec], cid: str, module: Module, new: list[CardRec]
) -> list[str]:
    """Slot ``new`` in right before ``cid``; returns their ids."""
    old = found[cid]
    first = old.order
    for rec in found.values():  # make room: cid and every later card move down
        if rec.module == old.module and rec.order >= first:
            rec.order += len(new)
    ids: list[str] = []
    for i, rec in enumerate(new):
        rec.order, rec.requires, rec.origin = first + i, list(old.requires), "edited"
        ids.append(new_id(module, rec.front, found))
        found[ids[-1]] = rec
    old.requires = [*old.requires, *ids]  # no rev bump: a rev bump clears flags
    return ids


def prereq(
    ctx: Context,
    subject: str,
    cid: str,
    parts: Sequence[card_split.Part],
    most: int = MAX_PREREQS,
) -> tuple[CardRec, list[str]]:
    """New cards ``parts`` (1 to ``most``) before ``cid``; ``cid``'s card, new ids."""
    anchor = card_split.live(ctx, subject, cid)
    new = card_split.drafts(ctx, anchor, parts, (1, most, "prereq"))
    _judged(ctx, subject, anchor.module, new)
    with LOCK:
        meta, plan = ctx.subjects.need_meta(subject), card_ops.need_plan(ctx, subject)
        found = ctx.subjects.cards(subject)
        module = {m.id: m for m in plan.modules}[
            card_split.live(ctx, subject, cid).module
        ]
        now = ctx.clock()
        for rec in new:
            rec.created, rec.tutor = now, {"added": now, PREREQ_FOR: cid}
        ids = _stage(found, cid, module, new)
        card_split.verify(ctx, found, plan, ids)
        module.cards = sum(
            c.module == module.id and not c.suspended for c in found.values()
        )
        ctx.subjects.commit(subject, meta, Change(plan=plan, cards=found))
    return found[cid], ids


def edit_of(cards: dict[str, CardRec], cid: str) -> list[str]:
    """The live cards ``cid``'s ``prereq`` edit made (``cid`` first); else ``[cid]``."""
    rec = cards.get(cid)
    serves = rec.tutor.get(PREREQ_FOR) if rec else None
    if rec is None or rec.suspended or not serves:
        return [cid]
    same = [
        k
        for k, c in cards.items()
        if k != cid
        and not c.suspended
        and c.tutor.get(PREREQ_FOR) == serves
        and c.tutor.get("added") == rec.tutor.get("added")
    ]
    return [cid, *same]


def remove_edit(ctx: Context, subject: str, cid: str) -> list[str]:
    """The Editor's Remove: every live card of ``cid``'s edit; returns their ids.

    A card no ``prereq`` made is removed alone. Each goes as ``card_ops.remove``
    takes a card (``editor_removed``, its ``requires_of`` kept), in one commit.
    """
    with LOCK:
        ids = edit_of(ctx.subjects.cards(subject), cid)
        card_ops.remove_all(ctx, subject, ids, by_tutor=False)
    return ids
