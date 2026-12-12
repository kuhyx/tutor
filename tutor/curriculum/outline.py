# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Draft a module in two steps: an outline, then every card side by side.

One call that writes all of a module's cards thinks through them in a row:
on a Lean-checked subject that was 15 to 30 minutes for twelve proofs
(kuhy, 2026-12-12: "make it 10x faster"). Here the drafter (same system
prompt and module prompt; at ``high`` effort, ``tiers.OUTLINE``) first lists the cards it would write, ``id`` and
``front`` only, in teaching order (:data:`OUTLINE`); then each card is written
by its own call that sees the whole outline (:data:`ONE`), all at once
(``fanout``), so the module takes about as long as its slowest card. The
answers come back in outline order, as one drafted list for ``vet``; or
:func:`plan` returns the outline and the one-card writer, and
``vet.stream`` checks each card as soon as its own call returns.
"""

from __future__ import annotations

from typing import TYPE_CHECKING, Any, Final

from tutor.curriculum import fanout
from tutor.curriculum.draft_prompt import CARDS_SCHEMA
from tutor.curriculum.modelcall import STRING, array_of, strict_object

if TYPE_CHECKING:
    from collections.abc import Callable

    from tutor.curriculum.context import ModelFn

OUTLINE_SCHEMA: Final = strict_object(
    {"cards": array_of(strict_object({"id": STRING, "front": STRING}))}
)
OUTLINE: Final = """

STEP 1 OF 2 (outline). Do not write the cards yet. List the cards you would \
write for this module, in the order of your answer (simplest first, item \
cards before the list card that requires them), each by its `id` and its \
`front` (the exact question), within the card limit. In step 2 every card \
is written on its own from this list, so each front must ask a different \
question."""
ONE: Final = """

STEP 2 OF 2 (one card). The module's cards were outlined as follows (id: \
front), in order:
{outline}
Write ONLY card `{cid}` (front: {front}), with every field, following every \
rule above. Keep its id and its question (you may tighten the wording). The \
other cards are written by others at the same time: do not ask what they \
ask; `requires` may name their ids. Answer with exactly one card."""


def _outline(raw: dict[str, Any], limit: int) -> list[tuple[str, str]]:
    """The outlined (id, front) pairs: well formed, ids unique, at most ``limit``."""
    found = raw.get("cards")
    out: list[tuple[str, str]] = []
    for item in found if isinstance(found, list) else []:
        if not isinstance(item, dict):
            continue
        cid, front = item.get("id"), item.get("front")
        if isinstance(cid, str) and isinstance(front, str) and cid.strip():
            if cid not in {c for c, _ in out}:
                out.append((cid, front))
    return out[:limit]


def plan(
    model: ModelFn, system: str, text: str, limit: int, planner: ModelFn | None = None
) -> tuple[list[tuple[str, str]], Callable[[tuple[str, str]], list[object]]]:
    """The outline and the writer of one outlined card.

    ``planner`` (default ``model``) makes the outline; the writer makes one
    call by ``model`` and returns [] or the one card it wrote.
    """
    ask = planner or model
    planned = _outline(ask(system, text + OUTLINE, OUTLINE_SCHEMA), limit)
    listed = "\n".join(f"- {cid}: {front}" for cid, front in planned)

    def one(pair: tuple[str, str]) -> list[object]:
        cid, front = pair
        ask = ONE.format(outline=listed, cid=cid, front=front)
        cards = model(system, text + ask, CARDS_SCHEMA).get("cards")
        return list(cards[:1]) if isinstance(cards, list) else []

    return planned, one


def draft(
    model: ModelFn, system: str, text: str, limit: int, planner: ModelFn | None = None
) -> list[object]:
    """The module's drafted cards: the outline, then one call per card."""
    planned, one = plan(model, system, text, limit, planner)
    return [card for got in fanout.each(one, planned) for card in got]
