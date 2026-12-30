# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Merge subjects INTO one of them: its id, files and history stay.

The pure half of ``merge-subjects --into ID`` when ``ID`` is itself a source
(the survivor); the other sources are absorbed. ``merge_cli`` does the writing.

Events are immutable and keyed on the subject, so an absorbed subject's
history cannot move. :func:`copies` writes it a second time under the
survivor's id, and the absorbed subject is archived, which masks the
originals. Every copy comes from a device id of its own per source device
(:func:`merged_dev`): the fold reads each review by a device that taught as a
drill, so copies of a phone's reviews must not share the worker's id. A copied
review has no ``dur_ms``: its minutes were paid once already.
"""

from __future__ import annotations

from dataclasses import replace
from typing import TYPE_CHECKING, Any, Final
import uuid

from tutor.curriculum.eventlog import DRILL, REVIEW_UNDO, SUBJECT_KINDS
from tutor.curriculum.fold import fold, is_drill, workers
from tutor.curriculum.ids import ulid
from tutor.curriculum.records import bad

if TYPE_CHECKING:
    from collections.abc import Iterable

    from tutor.curriculum.merge import Part
    from tutor.curriculum.records import Module, Plan

Ref = tuple[str, str]  # (subject, card)
DEV_PREFIX: Final = "6d657267-"  # "merg" in hex: the devices of copied events


def merged_dev(into: str, dev: str) -> str:
    """The device id of ``dev``'s events copied to ``into``: always the same.

    Shaped as a uuid4, the only device ids the app pulls (``ids.dart``).
    """
    raw = uuid.uuid5(uuid.NAMESPACE_URL, f"{into}/{dev}").bytes
    return DEV_PREFIX + str(uuid.UUID(bytes=raw, version=4))[len(DEV_PREFIX) :]


def sinks(plan: Plan) -> list[str]:
    """The modules no other module requires: all mastered = the plan is done."""
    required = {r for m in plan.modules for r in m.requires}
    return [m.id for m in plan.modules if m.id not in required]


def link(parts: list[Part], into: str) -> list[Part]:
    """``needs`` / ``waiting`` on a source now name ``into``'s own modules.

    A need of a whole source becomes its :func:`sinks`: on all of ``into`` the
    module would wait for itself.
    """
    ends = {p.subject: sinks(p.plan) for p in parts}

    def moved(refs: list[str]) -> list[str]:
        out: list[str] = []
        for ref in refs:
            subject, _, module = ref.partition("/")
            if subject not in ends:
                out.append(ref)
            else:
                out += [f"{into}/{m}" for m in ([module] if module else ends[subject])]
        return list(dict.fromkeys(out))

    def one(module: Module) -> Module:
        return replace(module, needs=moved(module.needs), waiting=moved(module.waiting))

    return [
        replace(p, plan=replace(p.plan, modules=[one(m) for m in p.plan.modules]))
        for p in parts
    ]


def drop_twins(parts: list[Part], into: str) -> tuple[list[Part], set[Ref]]:
    """The absorbed parts without the cards the survivor has too, and those cards.

    A twin has the survivor's id, back and source; the same id on another card
    is left in, and ``merge.build`` refuses it.
    """
    mine = next(p for p in parts if p.subject == into)
    known = {(c.get("name"), c.get("card")) for c in mine.concepts}
    out: list[Part] = []
    gone: set[Ref] = set()
    for part in parts:
        twins = {
            cid
            for cid, card in part.cards.items()
            if part is not mine
            and (kept := mine.cards.get(cid)) is not None
            and (kept.back, kept.source) == (card.back, card.source)
        }
        if not twins:
            out.append(part)
            continue
        gone |= {(part.subject, cid) for cid in twins}
        cards = {cid: c for cid, c in part.cards.items() if cid not in twins}
        lost = {part.cards[cid].module for cid in twins}
        modules = [
            replace(
                m,
                cards=sum(c.module == m.id and not c.suspended for c in cards.values()),
            )
            if m.id in lost
            else m
            for m in part.plan.modules
        ]
        out.append(
            replace(
                part,
                plan=replace(part.plan, modules=modules),
                cards=cards,
                paths={k: v for k, v in part.paths.items() if k not in twins},
                concepts=[
                    c
                    for c in part.concepts
                    if (c.get("name"), c.get("card")) not in known
                ],
            )
        )
    return out, gone


def skipped(events: Iterable[dict[str, Any]], into: str, twins: set[Ref]) -> set[Ref]:
    """The ``twins`` the survivor has a history of: theirs is not copied."""
    seen = {e["c"] for e in events if e.get("s") == into and "c" in e}
    return {ref for ref in twins if ref[1] in seen}


def copies(
    events: list[dict[str, Any]],
    into: str,
    absorbed: set[str],
    skip: set[Ref],
    now_ms: int,
) -> list[dict[str, Any]]:
    """Every card event of ``absorbed`` again, as ``into``'s, at its own ``at``.

    The eids are minted now, in fold order: a reader takes only keys above the
    newest it has seen, and a later merge writes to the same devices.
    """
    worker_devs = workers(events)
    eids: dict[str, str] = {}
    out = []
    for event in sorted(events, key=lambda e: (e["at"], e["eid"])):
        if event.get("s") not in absorbed or event["k"] in SUBJECT_KINDS:
            continue
        if (event["s"], event["c"]) in skip:
            continue
        eids[event["eid"]] = eid = ulid(now_ms)
        dev = merged_dev(into, event["dev"])
        copy = {**event, "dev": dev, "eid": eid, "s": into}
        if event["k"] == "review":
            copy.pop("dur_ms", None)
            if is_drill(event, worker_devs):
                copy["src"] = DRILL
        out.append(copy)
    # An undo names the copy of its review; one of an unknown review did nothing.
    return [
        {**e, "of": eids[e["of"]]} if e["k"] == REVIEW_UNDO else e
        for e in out
        if e["k"] != REVIEW_UNDO or e["of"] in eids
    ]


def verify(
    events: list[dict[str, Any]],
    copied: list[dict[str, Any]],
    into: str,
    absorbed: set[str],
    skip: set[Ref],
) -> None:
    """``bad_request`` unless each copied card folds to exactly its old state."""
    before, after = fold(events), fold([*events, *copied])
    wrong = sorted(
        f"{s}/{c}"
        for (s, c), state in before.cards.items()
        if s in absorbed and (s, c) not in skip and after.card(into, c) != state
    )
    if wrong:
        msg = f"the copied history of {wrong} does not give the same state"
        raise bad(msg)
