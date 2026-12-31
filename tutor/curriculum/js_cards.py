# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``python -m tutor js-cards``: the JavaScript method cards, as their own subject.

The 98 cards of ``tutor/js_pack/`` (a file per module) came from the retired JsCards app
(kuhy, 2026-12-31): each front names a job, the back the call and its trap, the
code an example whose results Node printed. They are not part of the LeetCode
subject, because that one holds his screen lock.

The tool makes the subject when it is missing and adds the cards it lacks. It
marks none as taught, so nothing is due before he opens a lesson. A card that
exists is kept as it is, so running it again changes nothing. Try it on a copy
first (``--data``): on the live data dir it writes from outside the server's
process, so back that up.
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import sys
from typing import TYPE_CHECKING, Final

from tutor.curriculum import card_rules
from tutor.curriculum.context import Context
from tutor.curriculum.records import CardRec, Meta, Module, Plan
from tutor.curriculum.sql_cards import Seeded
from tutor.curriculum.subject_store import LOCK, Change
from tutor.store import data_dir

if TYPE_CHECKING:
    from collections.abc import Mapping

SUBJECT: Final = "javascript-methods"
TITLE: Final = "JavaScript methods"
GOAL: Final = (
    "Know the everyday JavaScript methods by heart: which call does the job, "
    "what it returns and whether it changes the original."
)
PACK: Final = Path(__file__).parents[1] / "js_pack"
MODULES: Final[Mapping[str, tuple[str, str]]] = {
    "arrays-change": ("Arrays: build and change", "Add, remove, sort, copy, join."),
    "arrays-read": ("Arrays: find and transform", "Search, test, map, filter, fold."),
    "strings": ("Strings", "Cut, search, replace, pad, split."),
    "maps-sets-objects": ("Maps, sets and objects", "Count, look up, loop, dedupe."),
    "numbers-sorting-copying": (
        "Numbers, sorting and copying",
        "Rounding, parsing, bits, sort orders, destructuring, copies.",
    ),
    "arrays-rare": ("Arrays: the rare ones", "Methods you meet now and then."),
    "strings-rare": ("Strings: the rare ones", "Methods you meet now and then."),
}


def pack() -> dict[str, CardRec]:
    """Every card of the pack by id, in teaching order."""
    rows = [
        (mid, row)
        for mid in MODULES
        for row in json.loads((PACK / f"{mid}.json").read_text(encoding="utf-8"))
    ]
    return {
        row["id"]: CardRec(
            module=mid,
            order=number,
            front=row["front"],
            back=row["back"],
            source=row["source"],
            excerpt=row["excerpt"],
            code=row["code"],
            origin="seed",
        )
        for number, (mid, row) in enumerate(rows, start=1)
    }


def _checked(ctx: Context, out: Seeded) -> dict[str, CardRec]:
    """The cards the subject lacks whose excerpt is in its source (no lock held)."""
    have = ctx.subjects.cards(SUBJECT)
    ready: dict[str, CardRec] = {}
    for cid, rec in pack().items():
        if cid in have:
            continue
        if reason := card_rules.source_problem(ctx, cid, rec):
            out.skipped[cid] = f"excerpt check failed: {reason}"
            continue
        rec.created = ctx.clock()
        ready[cid] = rec
    return ready


def seed(ctx: Context) -> Seeded:
    """Make the subject if it is missing and add the cards it lacks; teach none."""
    out = Seeded()
    ready = _checked(ctx, out)
    if not ready:
        return out
    with LOCK:
        meta = ctx.subjects.meta(SUBJECT) or Meta(TITLE, GOAL, "active", ctx.clock())
        plan = ctx.subjects.plan(SUBJECT) or Plan(1, "approved", "", [])
        for mid, (title, summary) in MODULES.items():
            if plan.module(mid) is None:
                plan.modules.append(Module(mid, title, summary, status="ready"))
        found = ctx.subjects.cards(SUBJECT)
        fresh = {cid: rec for cid, rec in ready.items() if cid not in found}
        found |= fresh
        card_rules.check_set(found, {m.id: m for m in plan.modules}, fresh)
        for mod in plan.modules:
            mod.cards = sum(
                c.module == mod.id and not c.suspended for c in found.values()
            )
        ctx.subjects.commit(SUBJECT, meta, Change(plan=plan, cards=found))
    out.added += list(fresh)
    return out


def main(argv: list[str]) -> int:
    """Add the pack's cards; print ``{added, taught, skipped}``; 1 if skipped."""
    parser = argparse.ArgumentParser(
        prog="python -m tutor js-cards", description=__doc__
    )
    parser.add_argument("--data", type=Path, default=None, help="data dir")
    args = parser.parse_args(argv)
    got = seed(Context(args.data or data_dir()))
    sys.stdout.write(json.dumps(got.__dict__, indent=1) + "\n")
    return 1 if got.skipped else 0
