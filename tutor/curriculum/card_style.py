# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A subject's ``card_style``: kuhy's standing rule for its cards.

``profile.json`` (PC only) may hold ``card_style``, a short text such as
formal "Prove that ..." fronts, LaTeX math and a Lean 4 proof in ``code``.
Every call that writes or checks the subject's cards reads it after its own
rules: the draft prompts (``draft_prompt.with_style``), the judge and the
repair call (``vet``), and the redraft audit.

``module_style`` (``{"<module id>": {"card_style": ..., "code_check": ...}}``)
overrides both keys for one module, e.g. Lean proofs only on the math
module of a coding subject (:func:`for_module`).

Two more keys, on the subject or on one module:

* ``max_cards``: how many cards a module may get (:func:`limit`). Set, the
  drafter is also told to split and cover everything instead of keeping the
  module short (``draft_prompt.system``; kuhy, 2026-12-30: too many too
  atomic cards beat too few).
* ``never_name``: words no card may contain (:func:`banned`), e.g. every
  tool's name in a module about thinking tools in general. Each call reads
  the list with the style, and ``vet`` refuses a card that has one of them.
"""

from __future__ import annotations

import re
from typing import TYPE_CHECKING, Any, Final

if TYPE_CHECKING:
    from collections.abc import Sequence

HEAD: Final = (
    "Card style the learner asked for on this subject (it wins over the "
    "rules above where they clash; excerpt and budget rules still hold)"
)
NEVER: Final = (
    "Never name any of these, in no field of a card (the excerpt included); "
    "teach the idea behind them without a name"
)


def of(profile: dict[str, Any] | None) -> str:
    """The profile's ``card_style`` (stripped) and ``never_name``; "" when unset."""
    style = (profile or {}).get("card_style")
    words = banned(profile)
    never = f"{NEVER}: {', '.join(words)}." if words else ""
    lines = [style.strip() if isinstance(style, str) else "", never]
    return "\n".join(line for line in lines if line)


def limit(profile: dict[str, Any] | None, default: int) -> int:
    """The profile's ``max_cards``, or ``default`` when unset or not a count."""
    most = (profile or {}).get("max_cards")
    return most if type(most) is int and most > 0 else default


def banned(profile: dict[str, Any] | None) -> tuple[str, ...]:
    """The profile's ``never_name`` words; ``()`` when unset."""
    words = (profile or {}).get("never_name")
    if not isinstance(words, list):
        return ()
    return tuple(w.strip() for w in words if isinstance(w, str) and w.strip())


def named(words: Sequence[str], *texts: str) -> list[str]:
    """The ``words`` some text contains.

    Whole words in any case; a hyphen may stand for a space, and a plural
    "s" counts too.
    """
    text = "\n".join(texts)
    return [word for word in words if _pattern(word).search(text)]


def _pattern(word: str) -> re.Pattern[str]:
    parts = r"[\s-]+".join(re.escape(p) for p in re.split(r"[\s-]+", word) if p)
    return re.compile(rf"(?<!\w){parts}s?(?!\w)", re.IGNORECASE)


def for_module(profile: dict[str, Any] | None, module_id: str) -> dict[str, Any]:
    """``profile`` with ``module_style[module_id]`` laid over it."""
    base = dict(profile or {})
    table = base.get("module_style")
    over = table.get(module_id) if isinstance(table, dict) else None
    return base | over if isinstance(over, dict) else base


def add(text: str, style: str) -> str:
    """``text`` plus ``style`` under :data:`HEAD`; ``text`` alone if none."""
    return f"{text}\n\n{HEAD}:\n{style}" if style else text
