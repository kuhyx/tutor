# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Rules and repairs for the turns a weaker model writes (free and local).

``DOCS-free-model-review-2026-12.md``: on 2-3 Dec 2026 the free gateway
(OmniRoute ``free-best``) and the local model (Ollama, ``local_session``)
held every session. Compared with Claude they turned probing into a guessing
game, said the answer in ``message`` and then checked it, posed the check in
``message`` with ``check`` null, sent empty ``check`` / ``check_result``
objects on turns with no check, and passed answers Claude failed.

:data:`ADDENDUM` goes at the END of such a session's system prompt (a weak
model weighs the last instructions most). :func:`normalise` repairs what the
code can see in the turn itself; the rest is the prompt's job. A weak model's
pass is never final: the cards it taught are marked ``unchecked`` (``src``
free or local) so Claude checks them in the next Claude session.
"""

from __future__ import annotations

import json
import logging
from typing import TYPE_CHECKING, Any, Final

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.conversation import CheckState

CLAUDE: Final = "claude"
FREE: Final = "free"
LOCAL: Final = "local"
WEAK: Final = frozenset({FREE, LOCAL})

_logger = logging.getLogger(__name__)

ADDENDUM: Final = """

# Rules for this session (read last, follow exactly)
You are standing in for the usual tutor. Your checks are re-checked later by
a stricter tutor, so grade the way it does.
1. `check` is null on every turn that does not pose a check. Never send
   {"question": ""}. When you pose one, it goes ONLY in `check`; `message`
   must not contain the question.
2. `check_result` is null unless you are grading the answer to the check you
   posed on the previous turn. Never send {"passed": false, "feedback": ""}.
3. Never state the card's answer (its back, or a word of it) in `message`
   before the learner has answered the check. Teach the idea with a small
   concrete example first, then ask him to state the rule himself.
4. Probing is not a guessing game. If he misses the same probe twice, stop
   asking "is it X?": teach it with a toy example, then pose the check.
5. A pass needs a TYPED answer that states the card's back in his own words,
   all of its parts. A tapped option ("(picked option)"), a single word you
   just said, or a repeat of your previous message never passes: set
   passed false and ask him to say it in a full sentence.
6. Never write that the card is done or finished. Keep card_done false; the
   learner ends the card.

Examples of the JSON fields:
- teaching turn, no check:  "check": null, "check_result": null
- posing a check:  "check": {"question": "Why does ...?", "concept": "..."},
  "check_result": null
- grading it next turn:  "check_result": {"passed": false, "feedback": "You
  named X but not why ..."}, "check": null
"""


def is_weak(backend: str) -> bool:
    """Whether ``backend`` names a free or local model (not Claude)."""
    return backend in WEAK


def _blank(found: object, key: str) -> bool:
    return isinstance(found, dict) and not str(found.get(key) or "").strip()


def normalise(
    logged: dict[str, Any], message: dict[str, Any], check: CheckState
) -> list[str]:
    """Repair a weak turn in place (transcript copy and page copy).

    ``check`` is the state BEFORE this turn is applied. Returns what was
    repaired (logged on the turn as ``weak_repairs``):

    * an empty ``check`` (no question) becomes null;
    * a ``check_result`` with no open check becomes null (nothing was asked,
      so nothing is graded);
    * a ``check_result`` whose ``feedback`` is empty and that did not pass
      becomes null (the model filled the field on a turn with no grade);
    * a check posed in the same turn as a pass of the open check, on the same
      concept (or none named), becomes null: the local model re-posed its
      own passed check and passed it again (session 20261130-123924).
    """
    fixed: list[str] = []
    if _blank(logged.get("check"), "question"):
        logged["check"] = message["check"] = None
        fixed.append("empty check")
    result = logged.get("check_result")
    if result is not None and not check.open:
        logged["check_result_dropped"] = result
        logged["check_result"] = message["check_result"] = None
        fixed.append("grade with no open check")
    elif (
        isinstance(result, dict)
        and not result.get("passed")
        and _blank(result, "feedback")
    ):
        logged["check_result"] = message["check_result"] = None
        fixed.append("empty grade")
    graded = logged.get("check_result")
    posed = logged.get("check")
    if (
        isinstance(graded, dict)
        and graded.get("passed")
        and isinstance(posed, dict)
        and _same_concept(str(posed.get("concept") or ""), check.concept)
    ):
        logged["check_dropped"] = posed
        logged["check"] = message["check"] = None
        fixed.append("check re-posed with its pass")
    return fixed


def _same_concept(posed: str, open_concept: str) -> bool:
    """A new check names no concept or the one just passed."""
    new = posed.strip().casefold()
    return not new or new == open_concept.strip().casefold()


def may_end(backend: str, check: CheckState) -> bool:
    """Whether a turn of ``backend`` may end its card (``card_done``).

    Claude decides as before. A free turn needs a passed check on the card
    (a tapped pass was already taken back by ``picked.refuse``); a local turn
    never sets ``card_done`` (``local_session``).
    """
    return not is_weak(backend) or check.passed > 0


def local_cards(transcript: Path) -> set[str]:
    """The cards of a session transcript that had a ``backend: local`` turn.

    A tutor row belongs to the card of the latest ``start`` / ``next_card``
    row before it. A missing or unreadable transcript has none.
    """
    try:
        lines = transcript.read_text(encoding="utf-8").splitlines()
    except OSError as err:
        _logger.warning("no transcript %s: %s", transcript, err)
        return set()
    card, found = "", set()
    for line in lines:
        try:
            row = json.loads(line)
        except ValueError:
            _logger.warning("skipping a bad line in %s", transcript)
            continue
        if not isinstance(row, dict):
            continue
        if row.get("type") in {"start", "next_card"} and row.get("card"):
            card = str(row["card"])
        elif row.get("type") == "tutor" and row.get("backend") == LOCAL and card:
            found.add(card)
    return found
