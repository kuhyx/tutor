# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``python -m tutor backfill-local [--window START END] [--write]``.

Before this release a card taught through LOCAL-model turns (Claude's outage,
``local_session.FallbackSession``) was never marked ``unchecked``, so Claude
never re-checked it (``DOCS-free-model-review-2026-12.md``). This lists the
cards of such turns and, with ``--write``, appends ``unchecked`` (``src:
local``) for each, so the next Claude session of the subject opens it as a
one-question check (``check_marks``).

A turn is local when its ``t`` falls in an outage window (``unavailable.jsonl``;
default the latest window) and the session is not a free chat: a card that
got a ``src: free`` mark in the window was a free card and already marked. A
card is listed only when it is taught now, not already ``unchecked``, and
has no ``checked`` event after the window. Without ``--write`` nothing is
written; a second ``--write`` adds nothing (the cards are then unchecked).
"""

from __future__ import annotations

import argparse
import json
import logging
from typing import TYPE_CHECKING, Any

from tutor.curriculum.context import Context
from tutor.curriculum.eventlog import CHECKED, FREE, LOCAL, unchecked_event
from tutor.store import data_dir

if TYPE_CHECKING:
    from collections.abc import Callable, Iterator
    from pathlib import Path

_logger = logging.getLogger(__name__)


def latest_window(root: Path) -> tuple[float, float] | None:
    """The last outage window of ``unavailable.jsonl`` (unix s), or None."""
    path = root / "unavailable.jsonl"
    rows = []
    if path.is_file():
        for line in path.read_text(encoding="utf-8").splitlines():
            try:
                row = json.loads(line)
            except ValueError:
                _logger.warning("skipping a bad line in %s", path)
                continue
            if isinstance(row, dict) and "start" in row and "end" in row:
                rows.append((float(row["start"]), float(row["end"])))
    return max(rows) if rows else None


def _rows(path: Path) -> Iterator[dict[str, Any]]:
    for line in path.read_text(encoding="utf-8").splitlines():
        try:
            row = json.loads(line)
        except ValueError:
            _logger.warning("skipping a bad line in %s", path)
            continue
        if isinstance(row, dict):
            yield row


def touched(root: Path, window: tuple[float, float]) -> dict[tuple[str, str], str]:
    """``(subject, card) -> session`` of every tutor turn inside ``window``.

    A turn tagged ``backend`` claude or free is skipped (this release tags
    every turn; older rows have no tag).
    """
    start, end = window
    found: dict[tuple[str, str], str] = {}
    for path in sorted((root / "sessions").glob("*.jsonl")):
        subject = card = ""
        for row in _rows(path):
            kind = row.get("type")
            if kind == "start":
                subject, card = (
                    str(row.get("subject") or ""),
                    str(row.get("card") or ""),
                )
            elif kind == "next_card" and row.get("card"):
                card = str(row["card"])
            elif kind == "tutor" and subject and card:
                t = row.get("t")
                local = row.get("backend") in {None, LOCAL}
                if isinstance(t, int | float) and start <= t <= end and local:
                    found.setdefault((subject, card), path.stem)
    return found


def candidates(ctx: Context, window: tuple[float, float]) -> list[tuple[str, str, str]]:
    """``(subject, card, session)`` to mark: taught locally, not checked since."""
    start_ms, end_ms = window[0] * 1000, window[1] * 1000
    events = ctx.log.read()
    free = {
        (e.get("s"), e.get("c"))
        for e in events
        if e.get("k") == "unchecked"
        and e.get("src") == FREE
        and start_ms <= e.get("at", 0) <= end_ms
    }
    checked = {
        (e.get("s"), e.get("c"))
        for e in events
        if e.get("k") == CHECKED and e.get("at", 0) > end_ms
    }
    fold = ctx.fold()
    out = []
    for (subject, card), session in sorted(touched(ctx.data_dir, window).items()):
        state = fold.card(subject, card)
        ref = (subject, card)
        if state.taught and not state.unchecked and ref not in free | checked:
            out.append((subject, card, session))
    return out


def main(argv: list[str], make: Callable[[Path], Context] = Context) -> int:
    """CLI entry (``tutor.__main__.TOOLS``)."""
    parser = argparse.ArgumentParser(prog="python -m tutor backfill-local")
    parser.add_argument("--window", nargs=2, type=float, metavar=("START", "END"))
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    ctx = make(data_dir())
    window = tuple(args.window) if args.window else latest_window(ctx.data_dir)
    if window is None:
        print("no outage window (unavailable.jsonl)")
        return 1
    found = candidates(ctx, (window[0], window[1]))
    for subject, card, session in found:
        print(f"{subject}/{card} (session {session})")
    if not args.write:
        print(f"{len(found)} card(s); dry run, nothing written (--write)")
        return 0
    at = ctx.clock()
    marks = [
        unchecked_event((s, c), dev=ctx.device, at=at + i, src=LOCAL)
        for i, (s, c, _) in enumerate(found)
    ]
    ctx.log.append(marks)
    _logger.warning("backfill-local marked %d card(s) unchecked", len(marks))
    print(f"{len(marks)} card(s) marked unchecked (src: local)")
    return 0
