# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Flagged cards are reworked on their own: a redraft of just their modules.

A ``flag`` on a card's current rev (live card, active subject, approved
plan) that no redraft has tried yet is *open*. Once the newest open flag is
:data:`QUIET_MS` old (a burst of flags goes into one run), :func:`start`
queues a redraft of every module with an open flag (``run.start`` with
``only``); the server's drain (``relay.redraft_task``) builds it. Each flag
is tried once: its eid goes to ``redraft/auto.json`` when its module is
queued, and a flag older than a run that held its module (a manual
``redraft start``) counts as tried too. A redraft that keeps the flagged
card (no passing card) so never loops; a new flag on it is tried again.
"""

from __future__ import annotations

import logging
from typing import TYPE_CHECKING, Any, Final

from tutor.curriculum.redraft import run
from tutor.curriculum.subject_store import read_json, write_json

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.curriculum.context import Context

QUIET_MS: Final = 120_000  # wait this long after the newest open flag
_logger = logging.getLogger(__name__)


def _state(ctx: Context) -> Path:
    return run.root(ctx) / "auto.json"


def _tried(ctx: Context) -> set[str]:
    raw = read_json(_state(ctx), {})
    found = raw.get("tried", []) if isinstance(raw, dict) else []
    return {str(e) for e in found} if isinstance(found, list) else set()


def _held(ctx: Context) -> tuple[set[str], int]:
    """The modules of the last run and when it started (ms; 0: no run)."""
    raw = read_json(run.root(ctx) / "run.json", {})
    if not isinstance(raw, dict) or not isinstance(raw.get("units"), list):
        return set(), 0
    names = {f"{u.get('subject')}/{u.get('module')}" for u in raw["units"]}
    started = raw.get("started")
    return names, started if isinstance(started, int) else 0


def open_flags(ctx: Context) -> dict[str, list[dict[str, Any]]]:
    """``subject/module`` -> its open flag events, in log order."""
    tried, (held, started) = _tried(ctx), _held(ctx)
    live: dict[str, dict[str, Any]] = {}
    for subject in ctx.subjects.subjects():
        plan = ctx.subjects.plan(subject)
        if plan is not None and plan.status == "approved":
            live[subject] = ctx.subjects.cards(subject)
    found: dict[str, list[dict[str, Any]]] = {}
    for event in ctx.log.read():
        if event["k"] != "flag" or event["eid"] in tried:
            continue
        card = live.get(str(event.get("s")), {}).get(str(event.get("c")))
        if card is None or card.suspended or event.get("rev") != card.rev:
            continue
        name = f"{event['s']}/{card.module}"
        if name in held and int(event.get("at", 0)) < started:
            continue
        found.setdefault(name, []).append(event)
    return found


def start(ctx: Context) -> list[str]:
    """Queue the open flags' modules once they are quiet; returns the names.

    Never while a run is pending (the caller drains it first).
    """
    if run.pending(ctx):
        return []
    found = open_flags(ctx)
    if not found:
        return []
    newest = max(int(e.get("at", 0)) for events in found.values() for e in events)
    if ctx.clock() - newest < QUIET_MS:
        return []
    names = sorted(found)
    queued = run.start(ctx, only=frozenset(names))
    eids = _tried(ctx) | {e["eid"] for events in found.values() for e in events}
    write_json(_state(ctx), {"tried": sorted(eids)})
    _logger.info(
        "flagged cards: redrafting %s (%d units)", ", ".join(names), len(queued)
    )
    return names
