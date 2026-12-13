# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Which flagged cards still wait for a fix (``flag_fix``), one entry per card.

A ``flag`` on a card's current rev (live card, active subject, approved
plan) is *open* until a fix has tried it: its eid goes to
``redraft/auto.json`` (:func:`mark`) when a fix ends, done or not, so a fix
that cannot help never loops; a new flag on the card is open again. A flag
older than a redraft run that held its module counts as tried too (that run
read it).
"""

from __future__ import annotations

from dataclasses import dataclass, field
import threading
from typing import TYPE_CHECKING, Any, Final

from tutor.curriculum.redraft import run
from tutor.curriculum.subject_store import read_json, write_json

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.curriculum.context import Context

_LOCK: Final = threading.Lock()  # auto.json read-modify-write


@dataclass
class Flagged:
    """One card's open flags."""

    subject: str
    module: str
    card: str
    eids: list[str] = field(default_factory=list)
    reasons: list[str] = field(default_factory=list)
    seen: list[str] = field(default_factory=list)  # plan modules a fix was shown
    subjects: list[str] = field(default_factory=list)  # and subjects


def _state(ctx: Context) -> Path:
    return run.root(ctx) / "auto.json"


def tried(ctx: Context) -> set[str]:
    """The flag eids a fix (or the old module-wide rework) has tried."""
    raw = read_json(_state(ctx), {})
    found = raw.get("tried", []) if isinstance(raw, dict) else []
    return {str(e) for e in found} if isinstance(found, list) else set()


def mark(ctx: Context, eids: list[str]) -> None:
    """Record ``eids`` as tried."""
    with _LOCK:
        write_json(_state(ctx), {"tried": sorted(tried(ctx) | set(eids))})


def _held(ctx: Context) -> tuple[set[str], int]:
    """The modules of the last redraft run and when it started (ms; 0: none)."""
    raw = read_json(run.root(ctx) / "run.json", {})
    if not isinstance(raw, dict) or not isinstance(raw.get("units"), list):
        return set(), 0
    names = {f"{u.get('subject')}/{u.get('module')}" for u in raw["units"]}
    started = raw.get("started")
    return names, started if isinstance(started, int) else 0


def open_cards(ctx: Context) -> list[Flagged]:
    """Every card with an open flag, in the order of its first open flag."""
    done, (held, started) = tried(ctx), _held(ctx)
    live: dict[str, dict[str, Any]] = {}
    for subject in ctx.subjects.subjects():
        plan = ctx.subjects.plan(subject)
        if plan is not None and plan.status == "approved":
            live[subject] = ctx.subjects.cards(subject)
    found: dict[tuple[str, str], Flagged] = {}
    for event in ctx.log.read():
        if event["k"] != "flag" or event["eid"] in done:
            continue
        subject, cid = str(event.get("s")), str(event.get("c"))
        card = live.get(subject, {}).get(cid)
        if card is None or card.suspended or event.get("rev") != card.rev:
            continue
        if f"{subject}/{card.module}" in held and int(event.get("at", 0)) < started:
            continue
        entry = found.setdefault((subject, cid), Flagged(subject, card.module, cid))
        entry.eids.append(event["eid"])
        entry.reasons.append(str(event.get("reason", "")))
    return list(found.values())


def of_card(ctx: Context, subject: str, cid: str) -> Flagged | None:
    """``cid``'s open flags now, or None."""
    return next(
        (f for f in open_cards(ctx) if f.subject == subject and f.card == cid), None
    )
