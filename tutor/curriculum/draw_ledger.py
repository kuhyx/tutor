# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The cards ``draw-cards`` already asked a drawing for: its timer asks once.

``draw-cards --new`` (``tutor-draw.timer``) takes only the cards that are not in
``draw-cards-asked.json``. So a card whose drawing was refused is not paid for
again at every run, and a drawing the learner took off a card stays off. A run
without ``--new`` takes them all the same.
"""

from __future__ import annotations

from typing import TYPE_CHECKING, Final

from tutor.curriculum.subject_store import LOCK, read_json, write_json

if TYPE_CHECKING:
    from collections.abc import Iterable

    from tutor.curriculum.context import Context

FILE: Final = "draw-cards-asked.json"


def asked(ctx: Context) -> set[str]:
    """``subject/card`` of every card asked before."""
    found = read_json(ctx.data_dir / FILE, [])
    return set(found) if isinstance(found, list) else set()


def note(ctx: Context, subject: str, ids: Iterable[str]) -> None:
    """Add the cards ``ids`` of ``subject``."""
    with LOCK:
        before = asked(ctx)
        after = before | {f"{subject}/{cid}" for cid in ids}
        if after != before:
            write_json(ctx.data_dir / FILE, sorted(after))


def note_drawn(ctx: Context) -> None:
    """Add every card that holds a drawing now, whoever drew it."""
    for subject in ctx.subjects.subjects(archived=True):
        cards = ctx.subjects.cards(subject)
        note(ctx, subject, [cid for cid, rec in cards.items() if rec.visual])
