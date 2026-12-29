# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The tutor's structured turn: prose plus the machine-readable fields."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any, Final

from tutor import asks, card_requests, crop, figure, newlines, shader, wording
from tutor import choices as choices_mod

ELEMENT_KINDS: Final = (
    "dc_source",
    "ac_source",
    "switch",
    "push_button",
    "resistor",
    "lamp",
    "led",
    "coil",
    "relay_contact",
    "capacitor",
    "diode",
    "fuse",
    "motor",
)
_STR: Final = {"type": "string"}
# Every field a turn must carry, typed so callers can iterate it (the schema's
# own "required" list is inferred as ``object`` inside the nested dict).
REQUIRED_FIELDS: Final[tuple[str, ...]] = (
    "message",
    "questions",
    "low_effort",
    "check",
    "check_result",
    "images",
    "diagram",
    "concepts_mastered",
    "card_done",
)


MAX_ALTERNATIVES: Final = 3
_IMAGE_REQUEST: Final = {
    "type": "object",
    "properties": {"terms": {"type": "array", "items": _STR}},
    "required": ["terms"],
    "additionalProperties": False,
}
_IMAGES_DOC: Final = (
    "One entry per picture wanted, with NO limit on how many. Each entry is "
    '{"terms": [...]}: 1 to 3 alternative Commons search terms for the SAME '
    "thing, best first (2-3 plain words each); the app uses the first that "
    "finds a picture you then approve. A plain string is one term. In the "
    "picture-check reply instead: the pictures to keep, each its number as "
    'a string ("1", shown whole) or {"picture": "1", "crop": [left, top, '
    "right, bottom]} to show only that part, in percent of the picture's "
    "width and height."
)
_CHOICES_DOC: Final = (
    "One entry per `questions` entry, same order. A question with one right "
    "answer: exactly 3 short answers (each at most 12 words), the right one "
    "and two plausible wrong ones, mixed, none marked. An open question "
    "(diagnose, why, explain): []."
)


def _nullable(schema: dict[str, Any]) -> dict[str, Any]:
    return {"anyOf": [schema, {"type": "null"}]}


_ELEMENT: Final = {
    "type": "object",
    "properties": {
        "kind": {"type": "string", "enum": list(ELEMENT_KINDS)},
        "label": _STR,
    },
    "required": ["kind", "label"],
    "additionalProperties": False,
}
_CIRCUIT: Final = {
    "type": "object",
    "properties": {
        "name": _STR,
        "source": {
            "type": "object",
            "properties": {
                "kind": {"type": "string", "enum": ["dc_source", "ac_source"]},
                "label": _STR,
            },
            "required": ["kind", "label"],
            "additionalProperties": False,
        },
        "elements": {"type": "array", "items": _ELEMENT},
    },
    "required": ["name", "source", "elements"],
    "additionalProperties": False,
}
TURN_SCHEMA: Final = {
    "type": "object",
    "properties": {
        # Before ``message``: a turn known to ask no picture streams its text
        # while written (``tutor.draft_scan``); key order is writing order.
        "images": {
            "type": "array",
            "description": _IMAGES_DOC,
            "items": {"anyOf": [_IMAGE_REQUEST, crop.SCHEMA, _STR]},
        },
        "message": _STR,
        # Each question or task for the learner, one per entry; the page gives
        # every one its own answer box, so none is copied out of `message`.
        "questions": {"type": "array", "items": _STR},
        # Tap targets under each question (``tutor.choices`` repairs them);
        # not in REQUIRED_FIELDS, so a reply without them still parses.
        "choices": {
            "type": "array",
            "description": _CHOICES_DOC,
            "items": {"type": "array", "items": _STR},
        },
        "low_effort": {"type": "boolean"},
        "check": _nullable(
            {
                "type": "object",
                "properties": {
                    "question": _STR,
                    "concept": _STR,
                },
                # Typed, never tapped: `choices.repair_check` sets [].
                "required": ["question", "concept"],
                "additionalProperties": False,
            }
        ),
        "check_result": _nullable(
            {
                "type": "object",
                "properties": {"passed": {"type": "boolean"}, "feedback": _STR},
                "required": ["passed", "feedback"],
                "additionalProperties": False,
            }
        ),
        "diagram": _nullable(
            {
                "type": "object",
                "properties": {
                    "title": _STR,
                    "circuits": {"type": "array", "items": _CIRCUIT},
                },
                "required": ["title", "circuits"],
                "additionalProperties": False,
            }
        ),
        # Drawn by the app (``tutor.shader``); like ``choices``, optional to parse.
        "shader": _nullable(shader.SCHEMA),
        # Drawn by the app too (``tutor.figure``), checked in ``media.attach``.
        "figure": _nullable(figure.SCHEMA),
        "concepts_mastered": {"type": "array", "items": _STR},
        "card_done": {"type": "boolean"},
        # Deck changes (``tutor.edit_flow``); like ``choices``, optional to parse.
        "card_edits": card_requests.SCHEMA,
    },
    "required": [*REQUIRED_FIELDS, "choices", "shader", "figure", "card_edits"],
    "additionalProperties": False,
}


def asked(message: dict[str, Any]) -> list[str]:
    """Every question a page message puts to the learner: its own, then the check.

    Messages logged before ``questions`` existed have none of their own.
    """
    found = [str(q) for q in message.get("questions") or []]
    check = message.get("check")
    if isinstance(check, dict) and check.get("question"):
        found.append(str(check["question"]))
    return found


class TurnError(ValueError):
    """The model's reply does not match :data:`TURN_SCHEMA`."""


def image_requests(raw: object) -> tuple[tuple[str, ...], ...]:
    """The pictures a turn asks for, each as its alternative search terms.

    Turns logged before alternatives existed hold plain strings (one term per
    picture); both forms are read. Blank terms and empty requests are dropped
    and a request keeps at most :data:`MAX_ALTERNATIVES` terms.
    """
    found = []
    for item in raw if isinstance(raw, (list, tuple)) else ():
        if isinstance(item, dict):  # a kept picture is its number, cropped or not
            terms = item.get("terms", [item["picture"]] if "picture" in item else [])
        else:
            terms = item
        if not isinstance(terms, (list, tuple)):
            terms = [terms]
        kept = tuple(t for x in terms if (t := str(x).strip()))
        if kept:
            found.append(kept[:MAX_ALTERNATIVES])
    return tuple(found)


@dataclass(frozen=True)
class TutorTurn:
    """One tutor turn, validated."""

    message: str
    low_effort: bool
    questions: tuple[str, ...] = ()
    # Aligned with ``questions``: () or three answers each (``tutor.choices``).
    choices: tuple[tuple[str, ...], ...] = ()
    check: dict[str, Any] | None = None
    check_result: dict[str, Any] | None = None
    images: tuple[tuple[str, ...], ...] = ()
    # Picture-check reply only: picture number -> the part to show (``crop``).
    crops: dict[str, crop.Box] = field(default_factory=dict)
    diagram: dict[str, Any] | None = None
    shader: dict[str, str] | None = None
    figure: object = None  # as the model wrote it: ``figure.check`` reads it
    concepts_mastered: tuple[str, ...] = ()
    card_done: bool = False
    card_edits: tuple[card_requests.CardEdit, ...] = ()
    extras: dict[str, Any] = field(default_factory=dict)

    @classmethod
    def from_json(cls, raw: object) -> TutorTurn:
        """Validate a decoded JSON object, or raise :class:`TurnError`."""
        if not isinstance(raw, dict):
            msg = "turn must be a JSON object"
            raise TurnError(msg)
        missing = [key for key in REQUIRED_FIELDS if key not in raw]
        if missing:
            msg = f"turn is missing {missing}"
            raise TurnError(msg)
        if not isinstance(raw["message"], str) or not raw["message"].strip():
            msg = "message must be a non-empty string"
            raise TurnError(msg)
        if not isinstance(raw["low_effort"], bool):
            msg = "low_effort must be a boolean"
            raise TurnError(msg)
        if not isinstance(raw["questions"], list):
            msg = "questions must be a list"
            raise TurnError(msg)
        result = raw["check_result"]
        if result is not None and not (
            isinstance(result, dict) and isinstance(result.get("passed"), bool)
        ):
            msg = "check_result.passed must be a boolean"
            raise TurnError(msg)
        said = [wording.scrub(newlines.unescape(str(q))) for q in raw["questions"]]
        questions, choices = choices_mod.pair(*asks.split(said, raw.get("choices")))
        return cls(
            message=wording.scrub(newlines.unescape(raw["message"])).strip(),
            low_effort=raw["low_effort"],
            questions=questions,
            choices=choices,
            check=choices_mod.repair_check(raw["check"]),
            check_result=result,
            images=image_requests(raw["images"]),
            crops=crop.requested(raw["images"]),
            diagram=raw["diagram"],
            shader=shader.clean(raw.get("shader")),
            figure=raw.get("figure"),
            concepts_mastered=tuple(str(x) for x in raw["concepts_mastered"]),
            card_done=bool(raw["card_done"]),
            card_edits=card_requests.parse(raw.get("card_edits")),
        )
