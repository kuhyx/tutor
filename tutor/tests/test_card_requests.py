# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``card_edits`` in a turn: optional, read forgivingly, in the schema."""

from __future__ import annotations

from tutor.card_requests import ITEM_SCHEMA, CardEdit, SplitPart, parse
from tutor.models import REQUIRED_FIELDS, TURN_SCHEMA, TutorTurn
from tutor.tests.test_models import raw_turn


def test_card_edits_are_optional_but_in_the_schema() -> None:
    assert "card_edits" not in REQUIRED_FIELDS
    required = TURN_SCHEMA["required"]
    assert isinstance(required, list)
    assert "card_edits" in required
    assert TutorTurn.from_json(raw_turn()).card_edits == ()


def test_card_edits_parse_and_drop_junk() -> None:
    raw = raw_turn(
        card_edits=[
            {"op": "remove", "card": " c1 ", "reason": "wrong"},
            {"op": "edit", "front": "New?", "back": ""},
            {"op": "add", "topic": "a", "front": "F?", "back": "B.", "source": "u"},
            {"op": "explode"},
            "remove",
        ]
    )
    edits = TutorTurn.from_json(raw).card_edits
    assert edits == (
        CardEdit("remove", card="c1", reason="wrong"),
        CardEdit("edit", front="New?"),
        CardEdit("add", topic="a", front="F?", back="B.", source="u"),
    )


def test_parse_reads_only_lists() -> None:
    assert parse(None) == ()
    assert parse({"op": "remove"}) == ()
    assert parse([{"op": "remove", "card": 3}]) == (CardEdit("remove", card="3"),)


def test_mnemonic_and_split_ops_parse() -> None:
    child = {"front": "F?", "back": "B.", "source": "", "quote": "q"}
    edits = parse(
        [
            {"op": "mnemonic", "card": "c1", "text": " Coil:\n 24 V. "},
            {"op": "split", "card": "", "into": [child, "junk", {"front": 3}]},
            {"op": "split", "into": "nope"},
        ]
    )
    assert edits == (
        CardEdit("mnemonic", card="c1", text="Coil: 24 V."),
        CardEdit(
            "split",
            into=(SplitPart("F?", "B.", "", "q"), SplitPart(), SplitPart(front="3")),
        ),
        CardEdit("split"),
    )


def test_the_schema_names_the_new_ops_and_fields() -> None:
    props = ITEM_SCHEMA["properties"]
    assert isinstance(props, dict)
    assert {"mnemonic", "split"} <= set(props["op"]["enum"])
    required = ITEM_SCHEMA["required"]
    assert isinstance(required, list)
    assert {"text", "into"} <= set(required)
    assert props["into"]["items"]["required"] == ["front", "back", "source", "quote"]


def test_the_structure_ops_parse() -> None:
    child = {"front": "F?", "back": "B.", "source": "", "quote": "q"}
    edits = parse(
        [
            {"op": "prereq", "card": "c1", "into": [child], "ids": ["x"]},
            {"op": "requires", "card": "c1", "ids": [" c2 ", "", 3, "c 4"]},
            {"op": "requires", "ids": "c2"},
            {"op": "move", "card": "c1", "topic": "b", "before": "c2", "after": ""},
            {"op": "next", "card": "c3", "into": [child]},
        ]
    )
    assert edits == (
        CardEdit(
            "prereq", card="c1", into=(SplitPart("F?", "B.", "", "q"),), ids=("x",)
        ),
        CardEdit("requires", card="c1", ids=("c2", "3", "c 4")),
        CardEdit("requires"),
        CardEdit("move", card="c1", topic="b", before="c2"),
        CardEdit("next", card="c3"),
    )


def test_the_schema_names_the_structure_ops() -> None:
    props = ITEM_SCHEMA["properties"]
    assert isinstance(props, dict)
    assert {"prereq", "requires", "move", "next"} <= set(props["op"]["enum"])
    required = ITEM_SCHEMA["required"]
    assert isinstance(required, list)
    assert {"ids", "before", "after"} <= set(required)
    assert props["ids"] == {"type": "array", "items": {"type": "string"}}
