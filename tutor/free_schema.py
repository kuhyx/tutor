# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A free model's turn with no valid structured output: re-asked once.

On 3 Dec 2026 the free gateway's model (OmniRoute ``free-best``) failed the
CLI's StructuredOutput retries three times (``error_max_structured_output_retries``,
board entries ``tutor:b84ee7b3ef`` and ``tutor:494a1fefa4``); a plain resend
went through. A free turn the CLI closes with plain text and no structured
output at all counts the same. :func:`ask` therefore re-asks ONCE in the same
session with a corrective prompt (the exact fields, a null-check example).
Each failure goes
to the session transcript as an ``error`` row with its full detail. When the
re-ask fails too, the turn ends as ``free_unavailable`` (``retry``: the app
shows its retry), not as a tutor fault: ``model_fault`` files no free schema
failure, since it is the free model's output, not a tutor bug.

Claude's turns are not touched: a Claude schema failure stays a ``model_error``.
"""

from __future__ import annotations

import logging
from typing import TYPE_CHECKING, Final

from tutor import backend_mode, model_fault
from tutor.models import TURN_SCHEMA
from tutor.relay.errors import RequestError
from tutor.session import SessionError

if TYPE_CHECKING:
    from collections.abc import Callable
    from typing import Any

    from tutor.models import TutorTurn
    from tutor.session import Reply, TutorSession

_logger = logging.getLogger(__name__)

MARK: Final = model_fault.SCHEMA_MARK
CODE: Final = "free_unavailable"  # free_backend.CODE (not imported: a cycle)
CORRECTIVE: Final = (
    "[Your last reply was not valid structured output, so the learner saw "
    "nothing. Answer his last message again, now by calling the StructuredOutput "
    "tool ONCE with a JSON object holding exactly these fields: "
    + ", ".join(TURN_SCHEMA["required"])
    + ". message is non-empty text; card_done is false; a list field with "
    "nothing in it is []. On a turn that poses no check and grades none: "
    '"check": null, "check_result": null. No text outside the tool call.]'
)


def schema_failure(err: BaseException) -> bool:
    """Whether ``err`` is a turn that ended without valid structured output.

    The CLI's give-up (``MARK``), or a turn it closed with plain text and no
    structured output at all (``model_fault.NO_OUTPUT_MARK``).
    """
    detail = str(err)
    return isinstance(err, SessionError) and any(
        mark in detail for mark in model_fault.SCHEMA_MARKS
    )


def free_schema_failure(err: BaseException) -> bool:
    """A schema failure of a free-backend turn (``backend_mode.free``)."""
    return backend_mode.free() and schema_failure(err)


async def ask(
    session: TutorSession, prompt: str, log: Callable[[dict[str, Any]], None]
) -> tuple[TutorTurn, Reply]:
    """``session.ask(prompt)``; a free schema failure is re-asked once.

    ``log`` appends a row to the session transcript.
    """
    try:
        return await session.ask(prompt)
    except SessionError as err:
        if not free_schema_failure(err):
            raise
        _logger.warning("free model gave no structured output; re-asked once")
        log({"type": "error", "kind": MARK, "attempt": 1, "detail": str(err)})
    try:
        return await session.ask(f"{CORRECTIVE}\n\n{prompt}")
    except SessionError as err:
        if not free_schema_failure(err):
            raise
        log({"type": "error", "kind": MARK, "attempt": 2, "detail": str(err)})
        msg = "the free model gave no valid answer twice; try again"
        raise RequestError(msg, code=CODE, retry=True) from err
