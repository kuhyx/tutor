# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The ``requires`` and ``move`` card edits and their undo (deck-edits §1, §3).

- :func:`set_requires`: a card's ``requires`` becomes exactly the given ids.
- :func:`move`: a card goes to a module (its own by default), right before or
  after a card of it, else last; the cards from that slot on move down one.

Both stage the change under the subject lock, run every deck rule (known
ids, no cycle) plus :func:`forward_problem` (no card needs a card of a later
module) on the cards they touch, and commit once; a refusal is
``edit_refused`` and writes nothing. Neither bumps a ``rev``. Each marks the
card (``requires_was`` / ``moved``) so the Editor's Restore reverts it in one
step (:func:`revert`, through ``card_undo.restore``).
"""

from __future__ import annotations

from typing import TYPE_CHECKING, Any, Final

from tutor.cards import CardError
from tutor.curriculum import card_ops, card_rules
from tutor.curriculum.errors import EDIT_REFUSED, RequestError
from tutor.curriculum.subject_store import LOCK, Change

if TYPE_CHECKING:
    from collections.abc import Sequence

    from tutor.curriculum.context import Context
    from tutor.curriculum.records import CardRec, Plan

REQUIRES_WAS: Final = "requires_was"
MOVED: Final = "moved"
MARKS: Final = (REQUIRES_WAS, MOVED)  # a live card Restore reverts


def _refuse(message: str) -> RequestError:
    return RequestError(EDIT_REFUSED, message)


def _card(found: dict[str, CardRec], subject: str, cid: str) -> CardRec:
    rec = found.get(cid)
    if rec is None:
        msg = f"unknown card {cid!r} in {subject}"
        raise _refuse(msg)
    if rec.suspended:
        msg = f"{cid} is removed"
        raise _refuse(msg)
    return rec


def forward_problem(found: dict[str, CardRec], plan: Plan, touched: set[str]) -> str:
    """Why an edge at a ``touched`` card needs a card of a later module, or "".

    A later module only opens once the earlier one is taught (the module
    gate), so such a pair could never be taught.
    """
    rank = {m.id: i for i, m in enumerate(plan.modules)}
    for cid, rec in found.items():
        for need in rec.requires:
            if cid not in touched and need not in touched:
                continue
            other = found[need]  # known: ``check_set`` ran first
            if rank[other.module] > rank[rec.module]:
                return (
                    f"{cid} cannot require {need}: {need} is in the later topic "
                    f"{other.module}, which opens only after {rec.module} is taught"
                )
    return ""


def _commit(
    ctx: Context, subject: str, found: dict[str, CardRec], touched: set[str]
) -> None:
    """Every deck rule on the staged subject, then one commit (lock held)."""
    meta, plan = ctx.subjects.need_meta(subject), card_ops.need_plan(ctx, subject)
    try:
        # A move changes no card's content: the phone-page rule has nothing new.
        card_rules.check_set(found, {m.id: m for m in plan.modules}, ())
    except CardError as err:
        raise _refuse(str(err)) from err
    problem = forward_problem(found, plan, touched)
    if problem:
        raise _refuse(problem)
    for module in plan.modules:
        module.cards = sum(
            c.module == module.id and not c.suspended for c in found.values()
        )
    ctx.subjects.commit(subject, meta, Change(plan=plan, cards=found))


def set_requires(
    ctx: Context, subject: str, cid: str, ids: Sequence[str]
) -> tuple[CardRec, list[str]]:
    """``cid`` now needs exactly ``ids``; returns its card and the ids it gained."""
    with LOCK:
        found = ctx.subjects.cards(subject)
        rec = _card(found, subject, cid)
        want = list(dict.fromkeys(ids))
        for need in want:
            _card(found, subject, need)
        if want == rec.requires:
            msg = f"{cid} already requires exactly that"
            raise _refuse(msg)
        gained = [n for n in want if n not in rec.requires]
        rec.tutor = {
            **rec.tutor,
            REQUIRES_WAS: {"at": ctx.clock(), "requires": rec.requires},
        }
        rec.requires = want
        _commit(ctx, subject, found, {cid})
    return rec, gained


def _slot(
    found: dict[str, CardRec],
    subject: str,
    module: str,
    cid: str,
    place: tuple[str, str],
) -> int | None:
    """The order ``cid`` takes in ``module`` (None: after the last card)."""
    before, after = place
    if before and after:
        msg = "give before or after, not both"
        raise _refuse(msg)
    ref = before or after
    if not ref:
        return None
    other = _card(found, subject, ref)
    if ref == cid:
        msg = f"{cid} cannot move next to itself"
        raise _refuse(msg)
    if other.module != module:
        msg = f"{ref} is in {other.module}, not {module}"
        raise _refuse(msg)
    return other.order if before else other.order + 1


def move(
    ctx: Context, subject: str, cid: str, topic: str, place: tuple[str, str]
) -> CardRec:
    """``cid`` to ``topic`` ("" = its own), ``place`` = (before, after) card ids."""
    with LOCK:
        plan = card_ops.need_plan(ctx, subject)
        found = ctx.subjects.cards(subject)
        rec = _card(found, subject, cid)
        module = card_ops.find_module(plan, topic).id if topic else rec.module
        at = _slot(found, subject, module, cid, place)
        mark = {
            "at": ctx.clock(),
            "module": rec.module,
            "order": rec.order,
            "shifted": at,
        }
        if at is None:
            orders = [
                c.order for k, c in found.items() if c.module == module and k != cid
            ]
            at = max(orders, default=0) + 1
        else:
            for k, other in found.items():
                if k != cid and other.module == module and other.order >= at:
                    other.order += 1
        rec.module, rec.order = module, at
        rec.tutor = {**rec.tutor, MOVED: mark}
        _commit(ctx, subject, found, {cid})
    return rec


def revert(found: dict[str, CardRec], cid: str) -> None:
    """Undo the marked ``requires`` / ``move`` edits of live ``cid`` (lock held)."""
    rec = found[cid]
    was: dict[str, Any] = rec.tutor.get(REQUIRES_WAS) or {}
    moved: dict[str, Any] = rec.tutor.get(MOVED) or {}
    if was:
        rec.requires = [
            r for r in was.get("requires", []) if r in found and not found[r].suspended
        ]
    if moved:
        shifted = moved.get("shifted")
        if shifted is not None:  # the cards the move pushed down come back up
            for k, other in found.items():
                if k != cid and other.module == rec.module and other.order > shifted:
                    other.order -= 1
        rec.module, rec.order = str(moved["module"]), int(moved["order"])
    rec.tutor = {k: v for k, v in rec.tutor.items() if k not in MARKS}
