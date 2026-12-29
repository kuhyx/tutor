# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The card rules for curriculum cards: exactly :mod:`tutor.cards`' rules.

A stored card becomes a ``cards.Card`` whose topic is its module (title and
id prefixes), so the field / word-count / https / prefix checks, the
``requires`` cycle check, the engine, the gating and the system prompt all
work on generated cards unchanged.

The phone-page rule (``tutor.card_fit``: ``too tall for a phone: <field>``)
holds for every card a write makes or changes. A stored card is read without
it (it may predate the rule: ``python -m tutor fit-cards`` rewrites those),
and a write never refuses because of a card it did not touch.
"""

from __future__ import annotations

import logging
from typing import TYPE_CHECKING, Any

from tutor import cards
from tutor.curriculum import wiki

_logger = logging.getLogger(__name__)

if TYPE_CHECKING:
    from collections.abc import Collection

    from tutor.curriculum.context import Context
    from tutor.curriculum.records import CardRec, Module


def topic(module: Module) -> cards.Topic:
    """The module as a deck topic; no prefixes means any id is fine."""
    return cards.Topic(module.id, module.title, tuple(module.prefixes) or ("",))


def raw(cid: str, rec: CardRec) -> dict[str, Any]:
    """``rec`` in the deck file's card shape (optional keys only when set)."""
    return {
        "id": cid,
        "front": rec.front,
        "back": rec.back,
        "source": rec.source,
        "excerpt": rec.excerpt,
        "requires": list(rec.requires),
        **({"mnemonic": rec.mnemonic} if rec.mnemonic else {}),
        **({"code": rec.code} if rec.code else {}),
        **({"visual": rec.visual} if rec.visual else {}),
    }


def as_card(cid: str, rec: CardRec, module: Module, *, fit: bool = True) -> cards.Card:
    """``rec`` as a deck card; ``cards.CardError`` names what is wrong.

    ``fit=False``: a stored card being read, not written (no phone-page rule).
    """
    where = f"{module.id}/{cid}"
    return cards.validate_card(raw(cid, rec), topic(module), where, fit=fit)


def check_set(
    found: dict[str, CardRec],
    modules: dict[str, Module],
    changed: Collection[str] | None = None,
) -> None:
    """The whole subject: every card valid, every ``requires`` known, no cycle.

    The phone-page rule applies to the cards of ``changed`` (the ones this
    write makes or alters); ``None``: to every live card.
    ``cards.CardError`` (or a ``KeyError`` for an unknown module) on failure.
    """
    deck = [
        as_card(
            cid,
            rec,
            modules[rec.module],
            fit=cid in changed if changed is not None else not rec.suspended,
        )
        for cid, rec in found.items()
    ]
    cards.check_requires(deck)


def source_problem(ctx: Context, cid: str, rec: CardRec) -> str | None:
    """Why ``rec``'s excerpt is not in its source (fetched, cached), or None."""
    try:
        wiki.reseed(ctx.fetch, rec.source)
    except (OSError, ValueError) as err:
        _logger.warning("could not re-seed %s: %r", rec.source, err)
    mismatch = ctx.check(cid, rec.source, rec.excerpt)
    return None if mismatch is None else mismatch.reason
