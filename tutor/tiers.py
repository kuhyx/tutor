# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Which model does which job (kuhy, 2026-11-21; all cards on Opus 2026-12-24).

Every module's cards are written by ``DRAFT`` (Opus 5.6 at ``high``): a new
module, a requested regeneration and the backfill (``redraft``), with the
rule judge and the interrogation paths. Everything the learner repeats runs
on ``REPEAT`` (Sonnet at ``high``): the live tutor and its card edits, plans
and profiles. There is no fallback: a draft that Opus cannot write fails
(``model_failed`` / ``claude_unavailable``) and is retried, never written by
a weaker model.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import TYPE_CHECKING, Final

from tutor.session import MODEL, TURN_TIMEOUT

if TYPE_CHECKING:
    from tutor.session import Effort


@dataclass(frozen=True)
class Tier:
    """A model, its effort and how long one turn may take (seconds)."""

    name: str
    model: str
    effort: Effort
    timeout: float


DRAFT: Final = Tier("draft", "claude-opus-5-6", "high", 1800.0)
# The outline of a module's cards (``curriculum.outline``): which questions
# to ask, not the proofs. Same model and effort as ``DRAFT``, its own log name.
OUTLINE: Final = Tier("outline", "claude-opus-5-6", "high", 1800.0)
REPEAT: Final = Tier("repeat", MODEL, "high", TURN_TIMEOUT)
