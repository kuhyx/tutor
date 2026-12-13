# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The due gate: every due review first (kuhy, 2026-12-06, wider 2026-12-13).

A *retained* subject is one whose ``meta.status`` is ``completed`` (every
module mastered): it is learned, and its reviews keep it learned. Its *due*
cards are the review queue's (``DOCS-contract-curriculum.md`` §5: taught,
``due <= now``, not flagged at the card's rev, not suspended). Since
2026-12-13 every subject's due cards hold too ("first the cards that are
waiting, THEN go on learning"); a finished subject's come first. While any
is due (``DOCS-contract-retained.md``):

* the review queue lists them first (:func:`queue`, the app's
  ``reviewQueue``; both run ``contract/retained_queue_vectors.json``);
* no subject opens a new card: ``pick.pick`` refuses with the cards in
  ``gate_cards`` as ``subject/card`` keys (before the subject's own gate
  cards, which they never repeat) and ``retained_due``, their count; read
  mode reads nothing.

A card already taught (re-teach, struggle help, Claude's check of a card read
without it) and every review are never held. An archived subject is out:
``SubjectStore.subjects`` leaves it out and ``Context.fold`` masks it.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import TYPE_CHECKING, Final

from tutor.curriculum.theory_phase import GATED

if TYPE_CHECKING:
    from collections.abc import Collection, Mapping

    from tutor.curriculum.context import Context
    from tutor.curriculum.fold import Fold
    from tutor.curriculum.records import CardRec

RETAINED: Final = "completed"


@dataclass(frozen=True)
class Retained:
    """The retained subjects' due cards (``subject/card``, queue order)."""

    cards: tuple[str, ...] = ()
    due_at: int | None = None  # the earliest of them

    @property
    def held(self) -> bool:
        """Whether a card is due: nothing new opens."""
        return bool(self.cards)

    def besides(self, subject: str, cards: Collection[str]) -> Retained:
        """This hold less ``subject``'s ``cards`` (its own gate lists them)."""
        keys = {f"{subject}/{c}" for c in cards}
        left = tuple(k for k in self.cards if k not in keys)
        return Retained(left, self.due_at) if left else NOT_HELD


NOT_HELD: Final = Retained()


def _due(
    subject: str, cards: Mapping[str, CardRec], fold: Fold, now_ms: int
) -> list[tuple[int, str]]:
    """``(due, "subject/card")`` of the subject's cards in the queue at now."""
    out = []
    for cid, card in cards.items():
        state = fold.card(subject, cid)
        memory = state.fsrs_state()
        if memory is None or card.suspended or state.flagged(card.rev):
            continue
        if memory["due"] <= now_ms:
            out.append((memory["due"], f"{subject}/{cid}"))
    return out


def _rows(
    cards: Mapping[str, Mapping[str, CardRec]],
    retained: Collection[str],
    fold: Fold,
    now_ms: int,
) -> list[tuple[bool, int, str]]:
    """``(not retained, due, key)`` of every card in the queue, sorted."""
    return sorted(
        (subject not in retained, due, key)
        for subject, found in cards.items()
        for due, key in _due(subject, found, fold, now_ms)
    )


def queue(
    cards: Mapping[str, Mapping[str, CardRec]],
    retained: Collection[str],
    fold: Fold,
    now_ms: int,
) -> list[str]:
    """The due queue over ``cards`` (subject -> id -> card): ``retained`` first.

    Each part oldest due first, then by key: the app's ``reviewQueue``.
    """
    return [key for _, _, key in _rows(cards, retained, fold, now_ms)]


def subjects(ctx: Context) -> list[str]:
    """The retained subjects (not archived), sorted."""
    return [
        name
        for name in ctx.subjects.subjects()
        if (meta := ctx.subjects.meta(name)) is not None and meta.status == RETAINED
    ]


def hold(ctx: Context, fold: Fold, now_ms: int, subject: str | None = None) -> Retained:
    """Every subject's cards due at ``now_ms``, queue order (retained first).

    For a new card of a LeetCode subject the lock gates (``subject`` in
    ``theory_phase.GATED``) only that subject's own cards: "LeetCode is
    only LeetCode" (kuhy, 2026-12-13), and the lock shows its due cards
    first anyway (leetcode-guard ``DOCS-review-first.md``). Both ways: a
    LeetCode subject's due cards never hold another subject's new card.
    """
    names = ctx.subjects.subjects()
    if subject in GATED:
        names = [name for name in names if name == subject]
    else:  # and their due cards hold no other subject's new card
        names = [name for name in names if name not in GATED]
    found = {name: ctx.subjects.cards(name) for name in names}
    rows = _rows(found, subjects(ctx), fold, now_ms)
    if not rows:
        return NOT_HELD
    return Retained(tuple(key for _, _, key in rows), rows[0][1])
