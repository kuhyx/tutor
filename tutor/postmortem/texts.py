# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The current texts a post-mortem proposes changes to, read at analysis time.

The proposal (``skills_md``) diffs the /leetcode coaching skill, the card
drafting prompt and the planner prompt; without their current wording the
model could only name intents. Each text is capped; a missing one says so.
"""

from __future__ import annotations

import logging
from typing import Final

from tutor import coach_program
from tutor.curriculum import draft_prompt, planner
from tutor.relay.errors import RequestError

_logger = logging.getLogger(__name__)
CAP: Final = 12000


def cap(text: str, most: int = CAP) -> str:
    """``text`` cut to ``most`` characters, marked when cut."""
    return text if len(text) <= most else text[:most] + "\n[... cut]"


def skill() -> str:
    """The /leetcode SKILL.md the tutor's coach reads."""
    try:
        return cap(str(coach_program.call("skill")))
    except (OSError, RuntimeError, RequestError) as err:
        _logger.warning("post-mortem: no SKILL.md: %s", err)
        return f"(SKILL.md unreadable: {err})"


def drafting() -> str:
    """The card-drafting system prompt, with the LeetCode rules it adds."""
    gated = draft_prompt.gated_rules([])
    return cap(f"{draft_prompt.system(draft_prompt.GATED_MOST)}\n\n{gated}")


def section() -> str:
    """The prompt section holding all three current texts."""
    return "\n\n".join(
        [
            "# Current texts (diff your skills_md proposal against these)",
            f"## /leetcode coaching skill (SKILL.md)\n{skill()}",
            f"## Tutor card-drafting prompt\n{drafting()}",
            f"## Module planner prompt\n{cap(planner.SYSTEM)}",
        ]
    )
