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
from tutor.curriculum.draft_prompt import (
    GATED_MOST,
    GATED_SCHEMA,
    gated_rules,
    system,
)
from tutor.store import data_dir

if TYPE_CHECKING:
    from collections.abc import Callable

    from tutor.curriculum.context import Context

MIN_KEPT: Final = 4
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
    return out or [f"no coverage report for {subject} {module}"]


def main(argv: list[str], root: Callable[[], Path] = data_dir) -> int:
    """CLI: ``coverage SUBJECT [MODULE] [--data DIR]``."""
    parser = argparse.ArgumentParser(prog="python -m tutor coverage")
    parser.add_argument("subject")
    parser.add_argument("module", nargs="?")
    parser.add_argument("--data", type=Path, default=None, help="data dir")
    args = parser.parse_args(argv)
    for line in lines(args.data or root(), args.subject, args.module):
        print(line)
    return 0
