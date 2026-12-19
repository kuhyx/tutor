# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A right answer is never followed by "why?" or "say it again".

The app sends an answer box that a choice filled, unedited, as
``A: <choice> (picked option)`` (``app/lib/session/answers.dart``).

* A TYPED right answer to the open check ends it (:func:`end_on_pass`): a
  check the model poses in the same turn and any question asking to restate
  it are dropped, so the card ends with no repeat ask.
* A TAPPED answer could be a guess, so it never passes the check on its own:
  the model is told so before it answers (:func:`note`), and :func:`refuse`
  takes the pass, the mastery and ``card_done`` back out of the turn. The
  follow-up is ONE new question that applies the idea to a fresh case
  (kuhy, "redundant", feedback #1-2 of 2026-10-15), never a request to
  restate: a posed why or "in one sentence" ask is replaced by
  :data:`NEW_CASE`, and a remark that the tap may have been a guess is cut
  from the message. The fresh case is a typed check, so it cannot be tapped
  again: a right answer to it ends the check.

Fail-safe: a tap on any box counts, since a check turn asks nothing else.
Since 2026-10-17 a check is typed (no choices), so only a check logged
before then, resumed with its old chips, can still be tapped.
"""

from __future__ import annotations

import re
from typing import TYPE_CHECKING, Any, Final

if TYPE_CHECKING:
    from tutor.conversation import CheckState

MARKER: Final = "(picked option)"
_TAPPED: Final = re.compile(rf"^A: .*{re.escape(MARKER)}[ \t]*$", re.MULTILINE)
# The code-posed follow-up when the model's own is a restate (or missing).
NEW_CASE: Final = (
    "Now a new case: pick one example the idea applies to that we have not "
    "used yet, and give the concrete answer the idea gives for it."
)
NOTE: Final = (
    "check_answer: TAPPED - the learner answered the open check by tapping one "
    "of its choices. A tap alone never passes (rule 14). If it is wrong, grade "
    "it not yet as usual. If it is right, leave check_result null, say it is "
    "right in one sentence, and pose ONE new question as `check` that applies "
    "the same idea to a FRESH concrete case (a new value, line or example, "
    "one concrete answer, `choices` []). Never ask why, to say it in a "
    "sentence, to type it, or to restate it, and do not say the tap may be a "
    "guess. Grade that new case next turn; a right answer ends the check"
)
NOTE_QUESTION: Final = (
    "tapped: the learner tapped a choice. If it is right, say so and move on: "
    "if the point still needs proof, the next question applies the idea to a "
    "fresh concrete case (one concrete answer). Never ask why, to say it in a "
    "sentence or to type it again (rule 14)"
)
REFUSED: Final = (
    "Your last check_result passed a TAPPED choice. The app does not count a "
    "tap: the check is still open with a new case posed; grade the answer to it"
)
DROPPED: Final = (
    "The learner TYPED a right answer and you passed it: the check is over. "
    "The app dropped the further ask in that turn; never ask for the same "
    "point again"
)
# A request to restate, justify or retype what was just answered, in the
# languages the decks are in (English, Polish).
_RESTATE: Final = re.compile(
    r"\bwhy\b|\bin (?:one|a) (?:short )?sentence\b|\bown words\b"
    r"|\bsay (?:it|that|this)\b|\btype (?:it|that|this|the)\b|\brestate\b"
    r"|\bexplain (?:why|your|it|that)\b|\blike the card\b"
    r"|\bdlaczego\b|\bczemu\b|\buzasadni|\bwłasnymi słowami\b|\bswoimi słowami\b"
    r"|\bpowiedz to\b|\bjak w karcie\b|\bjednym zdaniem\b",
    re.IGNORECASE,
)
# A sentence of the message saying the tap may have been a guess, or asking
# for the answer again (typed, reworded, justified).
_GUESS_REMARK: Final = re.compile(
    r"[^.!?\n]*(?:\bguess|\ba tap\b|\btapp|\bpicked\b|\bfrom (?:the )?options\b"
    r"|\bone (?:short )?why\b|\btyped\b|\bown words\b|\bin your words\b"
    r"|\bhear it\b|\bin (?:one|a) (?:short )?sentence\b"
    r"|zgad|kliknię|wybrać z listy|z listy|uzasadni|własnym tekstem)"
    r"[^.!?\n]*[.!?]?\s*",
    re.IGNORECASE,
)


def tapped(text: str) -> bool:
    """Whether a learner reply carries an answer filled by a tapped choice."""
    return bool(_TAPPED.search(text))


def note(*, tap: bool, check_open: bool = True) -> list[str]:
    """The engine-note line for this reply (none when nothing was tapped)."""
    if not tap:
        return []
    return [NOTE] if check_open else [NOTE_QUESTION]


def restates(question: str) -> bool:
    """Whether ``question`` asks to say again, or justify, what was answered."""
    return bool(_RESTATE.search(question))


def _passed(logged: dict[str, Any]) -> bool:
    result = logged.get("check_result")
    return isinstance(result, dict) and bool(result.get("passed"))


def _drop_restates(logged: dict[str, Any], message: dict[str, Any]) -> list[str]:
    """Take restate questions (and their choices) out of both copies."""
    questions = list(logged.get("questions") or [])
    if not any(restates(str(q)) for q in questions):
        return []
    choices = list(logged.get("choices") or [[] for _ in questions])
    keep = [i for i, q in enumerate(questions) if not restates(str(q))]
    dropped = [str(questions[i]) for i in range(len(questions)) if i not in keep]
    logged["questions"] = message["questions"] = [questions[i] for i in keep]
    kept_choices = [choices[i] if i < len(choices) else [] for i in keep]
    logged["choices"] = message["choices"] = kept_choices
    return dropped


def end_on_pass(
    logged: dict[str, Any], message: dict[str, Any], check: CheckState
) -> bool:
    """A typed pass of the open check ends it: no further ask in that turn.

    ``check`` is the state before the turn applies. A ``check`` posed with
    the pass, and any question asking to restate the point, are dropped from
    both copies (logged as ``check_dropped_on_pass`` / ``questions_dropped``,
    so replay rebuilds exactly this). Returns ``True`` when anything was cut.
    """
    if not (check.open and _passed(logged)):
        return False
    cut = False
    if logged.get("check") is not None:
        logged["check_dropped_on_pass"] = logged["check"]
        logged["check"] = message["check"] = None
        cut = True
    if dropped := _drop_restates(logged, message):
        logged["questions_dropped"] = dropped
        cut = True
    return cut


def _cut_guess_remark(logged: dict[str, Any], message: dict[str, Any]) -> None:
    text = str(logged.get("message") or "")
    kept = _GUESS_REMARK.sub("", text).strip()
    if kept and kept != text.strip():
        logged["message"] = message["text"] = kept


def refuse(logged: dict[str, Any], message: dict[str, Any], check: CheckState) -> bool:
    """Strip a tapped reply's turn of everything a tap must not earn.

    ``logged`` is the transcript's copy of the turn, ``message`` the page's;
    both are edited, so replay rebuilds exactly this. A "not yet" stands (a
    wrong tap is a wrong answer). Otherwise the check stays open with ONE new
    case posed: the model's own question unless it only asks to restate or
    justify the tap (:func:`restates`), else :data:`NEW_CASE`. Restate
    questions and a "that may be a guess" remark are cut. Returns ``True``
    when the model's pass was taken back.
    """
    if logged.get("concepts_mastered"):
        logged["concepts_refused"] = logged["concepts_mastered"]
        logged["concepts_mastered"] = []
    if logged.get("card_done"):
        logged["card_done"], logged["card_done_tapped"] = False, True
    result = logged.get("check_result")
    if result is not None and not result.get("passed"):
        return False
    passed = result is not None
    if passed:
        logged["check_result_refused"] = result
        logged["check_result"] = message["check_result"] = None
    posed = logged.get("check")
    if not posed or restates(str(posed.get("question", ""))):
        if posed:
            logged["check_restate_replaced"] = posed
        posed = {"question": NEW_CASE, "concept": check.concept}
    logged["check"] = message["check"] = {**posed, "choices": []}
    # The new case is the one follow-up: no other question beside it.
    _drop_restates(logged, message)
    _cut_guess_remark(logged, message)
    return passed
