# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A subject's ``card_style``: kuhy's standing rule for its cards.

``profile.json`` (PC only) may hold ``card_style``, a short text such as
formal "Prove that ..." fronts, LaTeX math and a Lean 4 proof in ``code``.
Every call that writes or checks the subject's cards reads it after its own
rules: the draft prompts (``draft_prompt.with_style``), the judge and the
repair call (``vet``), and the redraft audit.
"""

from __future__ import annotations

from typing import Any, Final

HEAD: Final = (
    "Card style the learner asked for on this subject (it wins over the "
    "rules above where they clash; excerpt and budget rules still hold)"
)


def of(profile: dict[str, Any] | None) -> str:
    """The profile's ``card_style``, stripped; "" when unset."""
    style = (profile or {}).get("card_style")
    return style.strip() if isinstance(style, str) else ""


def add(text: str, style: str) -> str:
    """``text`` plus ``style`` under :data:`HEAD`; ``text`` alone if none."""
    return f"{text}\n\n{HEAD}:\n{style}" if style else text
