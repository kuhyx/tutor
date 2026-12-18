# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Rules and repairs for the turns a weaker model writes (free and local).

``DOCS-free-model-review-2026-12.md``: on 2-3 Dec 2026 the free gateway
(OmniRoute ``free-best``) and the local model (Ollama, ``local_session``)
held every session. Compared with Claude they turned probing into a guessing
game, said the answer in ``message`` and then checked it, posed the check in
``message`` with ``check`` null, sent empty ``check`` / ``check_result``
objects on turns with no check, and passed answers Claude failed.

On 18 Dec 2026 the local model swung the other way (feedback 8-16, "TOO
STRICT", ``DOCS-free-model-too-strict.md``): it failed
correct answers for not using the card's wording, made the learner repeat
a sentence it dictated, forbade a word, re-asked a failed check in
``questions`` so the learner's correct answer graded nothing, and never
ended the card. A weak pass is not final (Claude re-checks the card),
so the rules now lean to passing, and :func:`ends_on_pass` ends the card on
the pass itself.

:data:`ADDENDUM` goes at the END of such a session's system prompt (a weak
model weighs the last instructions most). :func:`normalise` repairs what the
code can see in the turn itself; the rest is the prompt's job. A weak model's
pass is never final: the cards it taught are marked ``unchecked`` (``src``
free or local) so Claude checks them in the next Claude session.
"""

from __future__ import annotations

from dataclasses import replace
import json
import logging
from typing import TYPE_CHECKING, Any, Final

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.conversation import CheckState
    from tutor.models import TutorTurn

CLAUDE: Final = "claude"
FREE: Final = "free"
LOCAL: Final = "local"
WEAK: Final = frozenset({FREE, LOCAL})

_logger = logging.getLogger(__name__)

ADDENDUM: Final = """

# Rules for this session (read last, follow exactly)
You are standing in for the usual tutor. It re-checks every card you pass
later, so your pass is never final: when an answer is right in meaning, pass.
1. `check` is null on every turn that does not pose a check. Never send
   {"question": ""}. When you pose one, it goes ONLY in `check`; `message`
   must not contain the question.
2. `check_result` is null unless you are grading the answer to the check you
   posed. Never send {"passed": false, "feedback": ""}.
3. Never state the card's answer (its back, or a word of it) in `message`
   before the learner has answered the check. Teach the idea with a small
   concrete example first, then ask him to state the rule himself.
4. Probing is not a guessing game. If he misses the same probe twice, stop
   asking "is it X?": teach it with a toy example, then pose the check.
   Never forbid a word ("without the word X"): he may use any word.
5. Grade the meaning, not the words. A TYPED answer that gets the card's core
   idea right passes: in his own words, in any language, with typos, short
   or long. Never ask him to say it "like the card", to repeat a sentence
   you wrote, to use a word you name, or to add a detail the check's
   question does not ask for. Fail only a wrong or missing core idea, and
   say in one sentence what is missing. A tapped option ("(picked option)"),
   a single word you just said, or a repeat of your previous message never
   passes.
6. After a failed answer, pose the same check again in `check` (not in
   `questions`). If he then answers it, grade it in `check_result`.
7. When you pass his answer, confirm it in one or two sentences and ask
   nothing more: the app ends the card. Keep card_done false.
8. Write in the language of the card and the learner, in short plain
   sentences with everyday words. If you are not sure a word exists, use a
   simpler one you are sure of. Never write "Here is a check." on a turn
   with no check.

Examples of the JSON fields:
- teaching turn, no check:  "check": null, "check_result": null
- posing a check:  "check": {"question": "Why does ...?", "concept": "..."},
  "check_result": null
- grading it next turn:  "check_result": {"passed": false, "feedback": "You
  named X but not why ..."}, "check": {"question": "Why does ...?", ...}
- a pass:  "check_result": {"passed": true, "feedback": "Right: ..."},
  "check": null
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
      so nothing is graded), except a :func:`late_pass`;
    * a ``check_result`` whose ``feedback`` is empty and that did not pass
      becomes null (the model filled the field on a turn with no grade);
    * a check posed in the same turn as a pass of the open check, on the same
      concept (or none named), becomes null: the local model re-posed its
      own passed check and passed it again (session 20261130-123924);
    * a message that is only the check lead-in ("Here is a check.") on a turn
      that poses no check shows the grade's feedback instead (20261218).
    """
    fixed: list[str] = []
    if _blank(logged.get("check"), "question"):
        logged["check"] = message["check"] = None
        fixed.append("empty check")
    result = logged.get("check_result")
    if result is not None and not check.open and not late_pass(result, check):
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
    if _lead_in_only(logged) and _say_the_grade(logged, message, result):
        fixed.append("check lead-in with no check")
    return fixed


def late_pass(result: object, check: CheckState) -> bool:
    """A pass of a check that already closed failed, none passed yet.

    The local model re-asks a failed check in ``questions`` (or after its
    last attempt), so no check is open when the learner answers it right
    (session 20261218-081942-b6a2: "zawarty w innym katalogu" passed three
    times, never counted). That pass grades the card's check.
    """
    return (
        isinstance(result, dict)
        and bool(result.get("passed"))
        and check.failed > 0
        and check.passed == 0
    )


_LEAD_INS: Final = frozenset({"here is a check", "here's a check"})


def _lead_in_only(logged: dict[str, Any]) -> bool:
    """The message is only the check lead-in, and the turn poses no check."""
    text = str(logged.get("message") or "").strip().rstrip(".:!").casefold()
    return logged.get("check") is None and text in _LEAD_INS


def _say_the_grade(
    logged: dict[str, Any], message: dict[str, Any], result: object
) -> bool:
    """Show the grade's feedback instead of a lead-in to no check.

    ``result``: the turn's grade, kept or dropped. No grade: nothing to say.
    """
    if not isinstance(result, dict):
        return False
    said = str(result.get("feedback") or "").strip()
    passed = "\N{CHECK MARK}" if result.get("passed") else ""
    logged["message"] = message["text"] = said or passed or "\N{CROSS MARK}"
    return True


def ends_on_pass(
    turn: TutorTurn, backend: str, check: CheckState, *, tap: bool
) -> TutorTurn:
    """A weak turn that passes the card's check also ends the card.

    The local model may not set ``card_done`` (``local_session``) and the
    free one rarely does, so the learner had to tap the done button after
    "your answer is correct" (feedback 9, 13, 16). Its pass of the open
    check, or a :func:`late_pass`, ends the card now; a tapped answer never
    does (``picked``). The card stays ``unchecked`` for Claude
    (``check_flagged.finish``). The turn asks nothing more.
    """
    result = turn.check_result
    if not is_weak(backend) or tap or turn.card_done or not isinstance(result, dict):
        return turn
    if not result.get("passed") or not (check.open or late_pass(result, check)):
        return turn
    return replace(turn, card_done=True, check=None, questions=(), choices=())


def _same_concept(posed: str, open_concept: str) -> bool:
    """A new check names no concept or the one just passed."""
    new = posed.strip().casefold()
    return not new or new == open_concept.strip().casefold()


def may_end(backend: str, check: CheckState) -> bool:
    """Whether a turn of ``backend`` may end its card (``card_done``).

    Claude decides as before. A free or local turn needs a passed check on
    the card (a tapped pass was already taken back by ``picked.refuse``); a
    local turn's own ``card_done`` is dropped (``local_session``), only
    :func:`ends_on_pass` sets it.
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
