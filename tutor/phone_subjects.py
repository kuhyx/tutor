# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Merge one change set the phone made to a subject into the PC's files.

Three-way by hash (:mod:`tutor.phone.units`): a part changed only on the phone
is taken, one changed on both sides keeps the PC's and puts the whole change
set aside in ``subjects/<s>/conflicts/<ulid>.json`` with a feedback report.
New cards, modules and concepts are joined. ``phone_subjects.json`` in the
data dir holds each taken set's answer and, per device, what was taken last:
a later set with an older ``base`` then does not clash with the phone's own
earlier change.
"""

from __future__ import annotations

from dataclasses import dataclass, field, replace
import logging
from typing import TYPE_CHECKING, Any, Final

from tutor import feedback
from tutor.curriculum.errors import RequestError
from tutor.curriculum.ids import valid_id
from tutor.curriculum.records import CardRec, Meta, Module, Plan
from tutor.curriculum.subject_store import (
    LOCK,
    Change,
    plan_json,
    read_json,
    write_json,
)
from tutor.phone.units import base_hash, card_core, plan_core

if TYPE_CHECKING:
    from collections.abc import Callable
    from pathlib import Path

    from tutor.curriculum.subject_store import SubjectStore

STATE: Final = "phone_subjects.json"
_NONE: Final = base_hash(None)
_STATE: Final = (  # a module's fields the fold owns
    "status",
    "recall",
    "cards",
    "waiting",
    "error",
    "error_kind",
    "pregenerated",
)
# Whatever a half-written or foreign node can raise while it is read.
_BAD: Final = (RequestError, TypeError, ValueError, KeyError, AttributeError)
_logger = logging.getLogger(__name__)


def _dict(value: object) -> dict[str, Any]:
    return value if isinstance(value, dict) else {}


@dataclass
class _Merge:
    """One change set on its way in."""

    sent: dict[str, str]  # item -> hash of what this device last had taken
    conflicts: list[str] = field(default_factory=list)

    def takes(
        self,
        item: str,
        change: dict[str, Any],
        hashes: tuple[str, str],
    ) -> bool:
        """Whether the phone's ``item`` replaces the PC's (hashes: PC, phone)."""
        here, phone = hashes
        base = change.get("base") or _NONE
        before = self.sent.get(item)
        self.sent[item] = phone
        if here == phone:
            return False
        if here in (base, before):
            return True
        if phone != base:
            self.conflicts.append(item)
        return False


def _hash(value: object, core: Callable[[dict[str, Any]], object]) -> str:
    return _NONE if value is None else base_hash(core(_dict(value)))


def _plan(
    merge: _Merge, change: dict[str, Any], here: Plan | None
) -> tuple[Plan | None, bool]:
    """``(the plan to write or None, whether the phone's was taken whole)``."""
    theirs = Plan.from_json(change["plan"])
    mine = None if here is None else plan_json(here)
    hashes = (_hash(mine, plan_core), _hash(plan_json(theirs), plan_core))
    if merge.takes("plan", change, hashes):
        if here is not None:  # the fold's module state stays the PC's
            theirs.modules = [_kept(here, m) for m in theirs.modules]
            theirs.rev = max(theirs.rev, here.rev + 1)
        return theirs, True
    if here is None or hashes[0] == hashes[1]:
        return None, False
    new = [m for m in theirs.modules if here.module(m.id) is None]
    if not new or "plan" not in merge.conflicts:
        return None, False
    here.modules += new
    here.rev += 1
    return here, False


def _kept(here: Plan, theirs: Module) -> Module:
    """``theirs`` with the state the PC's copy of that module has, if any."""
    mine = here.module(theirs.id)
    if mine is None:
        return theirs
    return replace(theirs, **{name: getattr(mine, name) for name in _STATE})


def _cards(merge: _Merge, changes: dict[str, Any], cards: dict[str, CardRec]) -> bool:
    """Apply the phone's card changes to ``cards``; whether any moved."""
    moved = False
    for cid, change in sorted(changes.items()):
        try:
            if not valid_id(cid):
                msg = "bad card id"
                raise ValueError(msg)
            raw = change.get("card")
            theirs = None if raw is None else CardRec.from_json(raw)
            here = cards.get(cid)
            hashes = (
                _hash(None if here is None else here.to_json(), card_core),
                _hash(None if theirs is None else theirs.to_json(), card_core),
            )
        except _BAD as err:
            _logger.warning("phone card %r is not usable, set aside: %s", cid, err)
            merge.conflicts.append(f"card:{cid}")
            continue
        if not merge.takes(f"card:{cid}", change, hashes):
            continue
        moved = True
        if theirs is None:
            del cards[cid]
        else:
            theirs.rev = max(theirs.rev, here.rev + 1 if here else 1)
            cards[cid] = theirs
    return moved


def _concepts(
    theirs: object, mine: list[dict[str, Any]]
) -> list[dict[str, Any]] | None:
    """``mine`` with the phone's new concepts appended; None when there are none."""
    known = {str(c.get("name")).casefold() for c in mine}
    out = list(mine)
    for concept in theirs if isinstance(theirs, list) else []:
        name = str(_dict(concept).get("name") or "").casefold()
        if name and name not in known:
            known.add(name)
            out.append(concept)
    return out if len(out) > len(mine) else None


def _status(meta: Meta, theirs: Meta) -> None:
    """Take the phone's status where it cannot undo a choice made on the PC.

    The phone sends no base for its meta, and the PC can change a status
    alone: so it goes only forward (``review_only`` is never left).
    """
    forward = meta.status in {"drafting", "draft", "failed"}
    if forward or (meta.status, theirs.status) == ("active", "completed"):
        meta.status, meta.error = theirs.status, theirs.error
        meta.error_kind = theirs.error_kind


def _apply(
    store: SubjectStore, subject: str, sent: dict[str, Any], merge: _Merge
) -> int:
    """Merge ``sent`` into ``subject``; returns the subject's rev after it."""
    meta = store.meta(subject)
    created = meta is None
    if created:
        if not sent.get("new"):  # merged away or removed here: never revived
            merge.conflicts.append("subject")
            return 0
        meta = Meta.from_json(_dict(sent.get("meta")))
        meta.rev = 0
    change = Change()
    if _dict(sent.get("plan")).get("plan") is not None:
        try:
            change.plan, whole = _plan(merge, sent["plan"], store.plan(subject))
            if change.plan is not None:
                plan_json(change.plan)  # over the size limit: refuse it here
            if whole and not created:
                theirs = Meta.from_json(_dict(sent.get("meta")))
                # A PC change of either comes with a new plan, so none is lost.
                meta.title, meta.goal = theirs.title, theirs.goal
                _status(meta, theirs)
        except _BAD as err:
            _logger.warning("phone plan of %s is not usable: %s", subject, err)
            change.plan = None
            merge.conflicts.append("plan")
    cards = store.cards(subject)
    if _cards(merge, _dict(sent.get("cards")), cards) or created:
        change.cards = cards
    change.concepts = _concepts(sent.get("concepts"), store.concepts(subject))
    return store.commit(subject, meta, change).rev


def _report(
    store: SubjectStore, subject: str, ulid: str, sent: object, items: list[str]
) -> None:
    """Keep the phone's version and say so once."""
    path = store.dir(subject) / "conflicts" / f"{ulid}.json"
    write_json(path, sent)
    if any(e.get("phone_change") == ulid for e in feedback.load()):
        return
    feedback.record(
        {
            "category": "other",
            "text": (
                f"The phone's changes to {subject} ({', '.join(items)}) clash "
                f"with this PC's. The PC's version stayed; the phone's is in {path}."
            ),
            "phone_change": ulid,
        }
    )


def take(
    store: SubjectStore, subject: str, dev: str, ulid: str, sent: object, at: int
) -> dict[str, Any]:
    """Merge one change set once; returns ``{"rev","conflict","at"}`` for it."""
    where: Path = store.root / STATE
    with LOCK:
        state = _dict(read_json(where, {}))
        done = state.setdefault("taken", {})
        if ulid in done:
            return dict(done[ulid])
        seen = state.setdefault("sent", {})
        merge = _Merge(dict(seen.get(f"{dev}/{subject}", {})))
        try:
            rev = _apply(store, subject, _dict(sent), merge)
        except _BAD as err:
            _logger.warning("phone change %s of %s set aside: %s", ulid, subject, err)
            rev = 0
            merge.conflicts.append("subject")
        if merge.conflicts:
            _report(store, subject, ulid, sent, merge.conflicts)
        seen[f"{dev}/{subject}"] = merge.sent
        done[ulid] = {"rev": rev, "conflict": bool(merge.conflicts), "at": at}
        write_json(where, state)
        return dict(done[ulid])
