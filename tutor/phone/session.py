# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The tutor's turn on the phone: Claude there, else the phone's small model.

The PC's tutor session with three differences. There is no bubblewrap in
proot, so Claude gets only web search and fetch, never a shell. Claude is
probed first (``reach``). The small model reads ~20-40 tokens a second, so it
gets the card, a few rules and the last messages instead of the whole system
prompt, and fills in a small form that is mapped onto the full turn.
"""

from __future__ import annotations

import asyncio
from dataclasses import replace
import json
import logging
import time
from typing import TYPE_CHECKING, Any, Final

from claude_agent_sdk import ClaudeSDKError

from tutor import outage, weak_model
from tutor.phone import llama, reach
from tutor.relay.phases import PhasedSession
from tutor.session import SessionError, isolated_options
from tutor.trace import traced

if TYPE_CHECKING:
    from collections.abc import Callable

    from tutor.cards import Card
    from tutor.local_session import Chat
    from tutor.relay.phases import PhaseSink
    from tutor.session import Prompt, Reply, TutorSession
    from tutor.trace import Observer

_logger = logging.getLogger(__name__)
TOOLS: Final = ["WebSearch", "WebFetch"]
BY: Final = {weak_model.CLAUDE: "phone_claude", weak_model.LOCAL: "phone_model"}
MAX_CARD: Final = 2000  # characters of the card; ~5000 in all, ~1500 tokens
MAX_TURN: Final = 600
KEPT_TURNS: Final = 4
RULES: Final = """You are a patient tutor on a phone. Teach ONLY the card below.
- Use only what the card says. If you are not sure, say so. Never invent facts.
- Write simple, short English: at most 5 sentences.
- First explain one step, then ask one short question about it.
- When the learner understands, ask a final question that needs the card's
  answer in the learner's own words and set "is_check" to true.
- Set "low_effort" to true when the learner's last message is filler or
  nonsense that does not try to answer. An honest "I don't know" is not.
- Never give away the answer to a question you ask."""
GRADE: Final = """The learner's last message answers this check question:
{question}
Compare it with the card's ANSWER. "verdict" is "pass" only if the answer has
its main point, else "fail"; "feedback" says why in one sentence."""
_TEXT: Final = {"type": "string"}
FORM: Final[dict[str, Any]] = {
    "type": "object",
    "properties": {
        "message": _TEXT,
        "question": _TEXT,
        "is_check": {"type": "boolean"},
        "low_effort": {"type": "boolean"},
    },
    "required": ["message", "question", "is_check", "low_effort"],
    "additionalProperties": False,
}
GRADING_FORM: Final[dict[str, Any]] = {
    **FORM,
    "properties": {
        "feedback": _TEXT,
        "verdict": {"type": "string", "enum": ["pass", "fail"]},
        **FORM["properties"],
    },
    "required": ["feedback", "verdict", *FORM["required"]],
}


def _cut(text: str, limit: int) -> str:
    """``text`` within ``limit``: its start and, mostly, its end."""
    if len(text) <= limit:
        return text
    head = limit // 4
    return f"{text[:head]} [...] {text[-(limit - head) :]}"


def _said(entry: dict[str, str]) -> str:
    """One kept turn as the small model reads it (a reply: only its text)."""
    if entry["role"] == "user":
        return _cut(entry["content"], MAX_TURN)
    turn = _structured(entry)
    asked = " ".join(str(q) for q in turn.get("questions") or [])
    text = str(turn.get("message") or entry["content"])
    return _cut(f"{text} {asked}".strip(), MAX_TURN)


def _structured(entry: dict[str, str]) -> dict[str, Any]:
    try:
        turn = json.loads(entry["content"])
    except ValueError as err:  # the CLI answered in prose: its text is used
        _logger.warning("a kept turn is not JSON: %s", err)
        return {}
    return turn if isinstance(turn, dict) else {}


def pending_check(history: list[dict[str, str]]) -> str:
    """The check question the learner is answering now, or ``""``."""
    if not history or history[-1]["role"] != "assistant":
        return ""
    check = _structured(history[-1]).get("check")
    return str(check.get("question") or "") if isinstance(check, dict) else ""


def small_prompt(card: Card | None, check: str) -> str:
    """The small model's system prompt: rules, card, and what to grade."""
    parts = [RULES]
    if card is not None:
        body = f"QUESTION: {card.front}\nANSWER: {card.back}\nSOURCE: {card.excerpt}"
        parts.append("CARD\n" + _cut(body, MAX_CARD))
    if check:
        parts.append(GRADE.format(question=_cut(check, MAX_TURN)))
    return "\n\n".join(parts)


def full_turn(small: dict[str, Any], concept: str, *, graded: bool) -> dict[str, Any]:
    """The small form as a turn of ``models.TURN_SCHEMA``."""
    question = str(small.get("question") or "").strip()
    check = {"question": question, "concept": concept}
    verdict = {
        "passed": small.get("verdict") == "pass",
        "feedback": str(small.get("feedback") or ""),
    }
    passed = graded and verdict["passed"]  # the card ends here: nothing more is asked
    asks = bool(question) and not passed
    return {
        "message": str(small.get("message") or question),
        "questions": [question] if asks else [],
        "low_effort": small.get("low_effort") is True,
        "check": check if asks and small.get("is_check") is True else None,
        "check_result": verdict if graded else None,
        "images": [],
        "diagram": None,
        "shader": None,
        "figure": None,
        "concepts_mastered": [],
        "card_done": False,
        "choices": [],
        "card_edits": [],
    }


class PhoneSession(PhasedSession):
    """A :class:`PhasedSession` that knows the phone's limits."""

    def __init__(
        self,
        prompt: str,
        sink: PhaseSink,
        card: Callable[[], Card | None],
        chat: Chat | None = None,
    ) -> None:
        """Teach the engine's current ``card``; nothing spawns yet."""
        options = replace(
            isolated_options(prompt), tools=TOOLS, allowed_tools=list(TOOLS)
        )
        super().__init__(traced(options), sink)
        self._card = card
        self._small = chat or llama.chat
        self._chat = self._teach

    @property
    def by(self) -> str:
        """Who gave the last turn (``message["by"]``)."""
        return BY.get(self.backend, "")

    async def ask_raw(self, prompt: Prompt, on_trace: Observer | None = None) -> Reply:
        """As the parent; a login the CLI refuses also goes to the small model."""
        if outage.probe is not None:  # off the loop: it may take two seconds
            try:
                await asyncio.to_thread(outage.probe, time.time())
            except outage.ClaudeUnavailableError as err:
                # The parent asks the probe again, from its cache.
                _logger.warning("%s; the small model is next", err)
                self._sink("loading_model")
        return await super().ask_raw(prompt, on_trace)

    async def _claude(self, prompt: Prompt, on_trace: Observer | None) -> Reply:
        """The CLI's turn; "please run /login" is an outage, not our failure."""
        try:
            return await super()._claude(prompt, on_trace)
        except (SessionError, ClaudeSDKError) as err:
            if not reach.login_failed(str(err)):
                raise
            until = int(time.time()) + reach.SPAN_S
            raise outage.ClaudeUnavailableError(outage.NOT_LOGGED_IN, until) from err

    def _teach(
        self, _system: str, messages: list[dict[str, str]], _schema: dict[str, Any]
    ) -> dict[str, Any] | None:
        """``local_session``'s chat hook, with the short prompt and form."""
        card, check = self._card(), pending_check(messages[:-1])
        recent = [
            {"role": m["role"], "content": _said(m)} for m in messages[-KEPT_TURNS:]
        ]
        while recent and recent[0]["role"] != "user":
            recent.pop(0)
        form = GRADING_FORM if check else FORM
        small = self._small(small_prompt(card, check), recent, form)
        if small is None:
            return None
        concept = card.front if card is not None else "the card"
        return full_turn(small, concept, graded=bool(check))


def session_factory(
    sink: PhaseSink, card: Callable[[], Card | None]
) -> Callable[[str], TutorSession]:
    """The phone engine's ``session_factory``."""
    return lambda prompt: PhoneSession(prompt, sink, card)
