# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Drafting a GATED (LeetCode) module against its problem list, and the report.

Post-mortem prefix-sums: six left/right-split problems and three interval
problems had no card, two cards had no problem. For a module of a
:data:`~tutor.curriculum.theory_phase.GATED` subject the drafter gets the
module's problems (:mod:`unit_problems`) and the coverage rules
(``draft_prompt.GATED_RULES``), answers with ``families`` / ``uncovered`` /
``twins`` next to the cards, and is capped at ``GATED_MOST`` cards. When the
first draft leaves problems uncovered (and the cap leaves room) ONE top-up
draft is asked for them. Orphans (cards no family names) are then dropped,
unless fewer than :data:`MIN_KEPT` cards would be left.

A regeneration (``regen``) keeps the earlier untaught cards its judge passes,
so the new draft lands next to them: binary-search had 28 live cards after
``apply-postmortem prefix-sums``. :func:`stale` names the earlier untaught
cards no family names; the worker suspends them after a gated draft, and
``coverage SUBJECT MODULE --prune`` does it for a module already drafted.
Taught cards and post-mortem cards always stay.

The report goes to ``subjects/<id>/coverage.json`` (module id -> report);
``python -m tutor coverage SUBJECT [MODULE]`` prints it.
"""

from __future__ import annotations

import argparse
import json
import logging
from pathlib import Path
from typing import TYPE_CHECKING, Any, Final

from tutor.curriculum import unit_problems
from tutor.curriculum.context import Context
from tutor.curriculum.draft_prompt import (
    GATED_MOST,
    GATED_SCHEMA,
    gated_rules,
    system,
)
from tutor.curriculum.subject_store import LOCK, Change
from tutor.store import data_dir

if TYPE_CHECKING:
    from collections.abc import Callable

    from tutor.curriculum.records import CardRec

MIN_KEPT: Final = 4
# The source host of the cards ``apply-postmortem`` adds (postmortem/future.py).
POSTMORTEM_HOST: Final = "postmortem.leetcode-coach.invalid"
_logger = logging.getLogger(__name__)
GATED_SYSTEM: Final = system(GATED_MOST)


def _list(raw: dict[str, Any], key: str) -> list[Any]:
    found = raw.get(key)
    return found if isinstance(found, list) else []


def _ids(cards: list[Any]) -> list[str]:
    return [str(c.get("id")) for c in cards if isinstance(c, dict) and c.get("id")]


def draft(
    ctx: Context, subject: str, module: str, text: str
) -> tuple[list[Any], dict[str, Any]]:
    """The drafted items for ``text`` (the usual prompt), and the coverage report."""
    problems = unit_problems.problems(subject, module)
    first = ctx.model(GATED_SYSTEM, f"{text}\n\n{gated_rules(problems)}", GATED_SCHEMA)
    cards = _list(first, "cards")[:GATED_MOST]
    families = _list(first, "families")
    uncovered = [str(s) for s in _list(first, "uncovered")]
    twins = _list(first, "twins")
    topped = False
    room = GATED_MOST - len(cards)
    if uncovered and room > 0 and problems:
        ask = (
            f"{text}\n\n{gated_rules(problems)}\n\nCards already drafted (id: front): "
            + json.dumps(
                {c.get("id"): c.get("front") for c in cards if isinstance(c, dict)}
            )
            + f"\nDraft at most {room} more card(s), ONLY for these uncovered "
            f"problems: {', '.join(uncovered)}. Report their families."
        )
        more = ctx.model(GATED_SYSTEM, ask, GATED_SCHEMA)
        cards += _list(more, "cards")[:room]
        families += _list(more, "families")
        uncovered = [str(s) for s in _list(more, "uncovered")]
        topped = True
    named = {
        str(c) for f in families if isinstance(f, dict) for c in f.get("cards") or []
    }
    orphans = [cid for cid in _ids(cards) if cid not in named] if problems else []
    if orphans and len(cards) - len(orphans) >= MIN_KEPT:
        cards = [
            c for c in cards if not (isinstance(c, dict) and c.get("id") in orphans)
        ]
        dropped = orphans
    else:
        dropped = []
    report = {
        "problems": [p["slug"] for p in problems],
        "families": families,
        "uncovered": uncovered,
        "twins": twins,
        "orphans_dropped": dropped,
        "orphans_kept": [o for o in orphans if o not in dropped],
        "topped_up": topped,
        "drafted": len(cards),
        "cap": GATED_MOST,
    }
    return cards, report


def path(root: Path, subject: str) -> Path:
    """``subjects/<id>/coverage.json`` under ``root``."""
    return root / "subjects" / subject / "coverage.json"


def save(
    root: Path, subject: str, module: str, report: dict[str, Any], kept: list[str]
) -> None:
    """Store ``module``'s report (with the ids that passed ``vet``/the gate)."""
    file = path(root, subject)
    try:
        found = json.loads(file.read_text(encoding="utf-8")) if file.exists() else {}
    except (OSError, ValueError) as err:
        _logger.warning("coverage file %s unreadable, rewritten: %s", file, err)
        found = {}
    found[module] = {**report, "kept": kept}
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_text(json.dumps(found, indent=1, ensure_ascii=False), encoding="utf-8")


def report(root: Path, subject: str, module: str) -> dict[str, Any]:
    """``module``'s stored report; ``{}`` when there is none or it is unreadable."""
    file = path(root, subject)
    try:
        found = json.loads(file.read_text(encoding="utf-8")) if file.exists() else {}
    except (OSError, ValueError) as err:
        _logger.warning("coverage file %s unreadable: %s", file, err)
        return {}
    rep = found.get(module) if isinstance(found, dict) else None
    return rep if isinstance(rep, dict) else {}


def stale(
    cards: dict[str, CardRec], module: str, rep: dict[str, Any], keep: set[str]
) -> list[str]:
    """The live cards of ``module`` that no family of ``rep`` names.

    ``keep`` (taught and just-drafted ids) and post-mortem cards stay. Nothing
    goes when the report lists no problem or fewer than :data:`MIN_KEPT` live
    cards would be left.
    """
    if not rep.get("problems"):
        return []
    named = {
        str(c)
        for f in rep.get("families") or []
        if isinstance(f, dict)
        for c in f.get("cards") or []
    }
    live = [cid for cid, c in cards.items() if c.module == module and not c.suspended]
    gone = sorted(
        cid
        for cid in live
        if cid not in named
        and cid not in keep
        and POSTMORTEM_HOST not in (cards[cid].source or "")
    )
    return gone if len(live) - len(gone) >= MIN_KEPT else []


def note_stale(root: Path, subject: str, module: str, gone: list[str]) -> None:
    """Add ``gone`` to ``module``'s report as ``stale_suspended``."""
    rep = report(root, subject, module)
    if not rep:
        return
    done = [*(rep.get("stale_suspended") or []), *gone]
    kept = list(rep.get("kept") or [])
    save(root, subject, module, {**rep, "stale_suspended": done}, kept)


def prune(ctx: Context, subject: str, module: str) -> list[str]:
    """Suspend ``module``'s :func:`stale` cards now (a module drafted earlier)."""
    taught = ctx.fold().taught_ids(subject)
    rep = report(ctx.subjects.root, subject, module)
    with LOCK:
        meta = ctx.subjects.need_meta(subject)
        plan = ctx.subjects.plan(subject)
        current = plan.module(module) if plan else None
        cards = ctx.subjects.cards(subject)
        gone = stale(cards, module, rep, set(taught))
        if not gone or plan is None or current is None:
            return []
        for cid in gone:
            cards[cid].suspended = True
        current.cards = sum(
            c.module == module and not c.suspended for c in cards.values()
        )
        ctx.subjects.commit(subject, meta, Change(plan=plan, cards=cards))
    note_stale(ctx.subjects.root, subject, module, gone)
    _logger.warning("coverage prune %s/%s suspended %s", subject, module, gone)
    return gone


def lines(root: Path, subject: str, module: str | None = None) -> list[str]:
    """The printed report: per module its families, uncovered problems and twins."""
    file = path(root, subject)
    if not file.exists():
        return [f"no coverage report for {subject} yet"]
    found: dict[str, Any] = json.loads(file.read_text(encoding="utf-8"))
    out: list[str] = []
    for mid, rep in found.items():
        if module and mid != module:
            continue
        kept = rep.get("kept") or []
        out.append(
            f"{mid}: {len(kept)} drafted card(s) kept (cap {rep.get('cap')}), "
            f"{len(rep.get('problems') or [])} problem(s)"
        )
        for fam in rep.get("families") or []:
            slugs = ", ".join(fam.get("slugs") or [])
            cards = ", ".join(fam.get("cards") or [])
            out.append(f"  family {fam.get('name')}: {slugs} -> {cards}")
        out.append(f"  uncovered: {', '.join(rep.get('uncovered') or []) or '(none)'}")
        twins = [
            f"{t.get('keep')} / hold {t.get('hold')}" for t in rep.get("twins") or []
        ]
        out.append(f"  twins: {'; '.join(twins) or '(none)'}")
        if rep.get("orphans_dropped"):
            out.append(f"  orphans dropped: {', '.join(rep['orphans_dropped'])}")
        if rep.get("stale_suspended"):
            gone = ", ".join(rep["stale_suspended"])
            out.append(f"  earlier cards suspended (no problem): {gone}")
    return out or [f"no coverage report for {subject} {module}"]


def main(argv: list[str], root: Callable[[], Path] = data_dir) -> int:
    """CLI: ``coverage SUBJECT [MODULE] [--data DIR] [--prune]``."""
    parser = argparse.ArgumentParser(prog="python -m tutor coverage")
    parser.add_argument("subject")
    parser.add_argument("module", nargs="?")
    parser.add_argument("--data", type=Path, default=None, help="data dir")
    parser.add_argument(
        "--prune",
        action="store_true",
        help="suspend MODULE's earlier untaught cards no family names",
    )
    args = parser.parse_args(argv)
    if args.prune:
        if not args.module:
            parser.error("--prune needs MODULE")
        gone = prune(Context(args.data or root()), args.subject, args.module)
        print(f"{args.module}: suspended {len(gone)} card(s): {', '.join(gone)}")
    for line in lines(args.data or root(), args.subject, args.module):
        print(line)
    return 0
