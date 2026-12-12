# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The Editor's undo of the tutor's card edits (build lane, like ``card_edit``).

- ``card_restore``: a card the tutor or the Editor removed comes back:
  un-suspended, and its id put back where it stood in the ``requires`` of the
  cards it was dropped from (recorded at removal, ``card_ops.remove``). A
  tutor-added card the Editor suspended before that was recorded has no
  record: it is only un-suspended. A split original (``card_split``) comes
  back the same way and its children are suspended again: the whole split is
  undone in one step. A live card the tutor moved or re-required
  (``card_moves``) gets its old module, order and ``requires`` back.
- ``card_remove``: a card the tutor added is suspended (never deleted), with
  ``card_ops.remove``'s rules: refused below 3 live cards in its module. A
  card of a ``prereq`` edit takes every live card of that edit with it
  (``card_prereq.remove_edit``).

A tutor rewrite needs no undo of its own: the Editor edits the text back.
Refusals are ``edit_refused``; nothing is written then.
"""

from __future__ import annotations

from typing import TYPE_CHECKING, Any

from tutor.cards import CardError
from tutor.curriculum import card_moves, card_prereq, card_rules, card_split
from tutor.curriculum.errors import EDIT_REFUSED, RequestError
from tutor.curriculum.ids import valid_id
from tutor.curriculum.records import bad
from tutor.curriculum.subject_store import LOCK, Change

if TYPE_CHECKING:
    from tutor.curriculum.context import Context
    from tutor.curriculum.records import CardRec


def _ids(body: dict[str, Any]) -> tuple[str, str]:
    subject, cid = body.get("subject"), body.get("card")
    if not valid_id(subject) or not valid_id(cid):
        msg = "subject and card must be ids"
        raise bad(msg)
    return str(subject), str(cid)


def _refuse(message: str) -> RequestError:
    return RequestError(EDIT_REFUSED, message)


def _restorable(rec: CardRec) -> bool:
    """Suspended with a removal record, or a tutor-added card (older Remove).

    Live: one the tutor moved or re-required (``card_moves.MARKS``).
    """
    if not rec.suspended:
        return any(k in rec.tutor for k in card_moves.MARKS)
    marks = ("removed", "editor_removed", "added", card_split.SPLIT)
    return any(k in rec.tutor for k in marks)


def _unsplit(cards: dict[str, CardRec], cid: str, now: int) -> None:
    """Suspend ``cid``'s live split children and drop them from ``requires``."""
    children = {k for k, c in cards.items() if c.split_of == cid and not c.suspended}
    for child in children:
        cards[child].suspended = True
        cards[child].tutor = {**cards[child].tutor, "unsplit": now}
    for other in cards.values():
        other.requires = [r for r in other.requires if r not in children]


def _unremove(cards: dict[str, CardRec], cid: str, now: int) -> None:
    """Un-suspend ``cid`` (and undo its split) with its ``requires`` edges."""
    rec = cards[cid]
    if card_split.SPLIT in rec.tutor:
        _unsplit(cards, cid, now)
    for other, at in dict(rec.tutor.get("requires_of") or {}).items():
        dep = cards.get(other)
        if dep is not None and cid not in dep.requires:
            dep.requires.insert(min(int(at), len(dep.requires)), cid)
    rec.suspended = False
    keep = {"added", "source", card_prereq.PREREQ_FOR, *card_moves.MARKS}
    rec.tutor = {k: v for k, v in rec.tutor.items() if k in keep}


def restore(ctx: Context, subject: str, cid: str) -> CardRec:
    """Un-suspend a removed ``cid`` with its ``requires`` edges, or revert a move."""
    with LOCK:
        meta = ctx.subjects.need_meta(subject)
        plan = ctx.subjects.plan(subject)
        cards = ctx.subjects.cards(subject)
        rec = cards.get(cid)
        if plan is None or rec is None:
            msg = f"unknown card {cid!r} in {subject}"
            raise _refuse(msg)
        if not _restorable(rec):
            msg = (
                f"{cid} was not removed by the tutor or the Editor; nothing to restore"
            )
            raise _refuse(msg)
        back = [cid] if rec.suspended else []  # a card back on the page must fit
        if rec.suspended:
            _unremove(cards, cid, ctx.clock())
        else:
            card_moves.revert(cards, cid)
        try:
            card_rules.check_set(cards, {m.id: m for m in plan.modules}, back)
        except CardError as err:  # e.g. an Editor edit since made a cycle
            raise _refuse(str(err)) from err
        for module in plan.modules:  # a split or a move changes more counts
            module.cards = sum(
                c.module == module.id and not c.suspended for c in cards.values()
            )
        ctx.subjects.commit(subject, meta, Change(plan=plan, cards=cards))
    return rec


def card_restore(body: dict[str, Any], ctx: Context) -> dict[str, Any]:
    """``card_restore``: ``{"subject","card"}`` -> ``{"card": id}``."""
    subject, cid = _ids(body)
    restore(ctx, subject, cid)
    return {"card": cid}


def card_remove(body: dict[str, Any], ctx: Context) -> dict[str, Any]:
    """``card_remove``: suspend a card the tutor added -> ``{"card": id}``."""
    subject, cid = _ids(body)
    found = ctx.subjects.cards(subject).get(cid)
    if found is not None and "added" not in found.tutor:
        msg = f"only a card the tutor added can be removed here, not {cid}"
        raise _refuse(msg)
    card_prereq.remove_edit(ctx, subject, cid)
    return {"card": cid}
