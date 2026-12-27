# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Every event the engine writes into a transcript is known to the take-in."""

from __future__ import annotations

import ast
import importlib
from pathlib import Path

from tutor import phone_take

# The modules that write session events, and dicts of theirs that are none.
WRITERS = "cardflow done_refusal edit_flow engine follow_up media repair upkeep".split()
BLOCKS = {"text"}  # a message's content block, not an event


def logged(name: str) -> set[str]:
    module = importlib.import_module(f"tutor.{name}")
    assert module.__file__ is not None
    found: set[str] = set()
    for node in ast.walk(ast.parse(Path(module.__file__).read_text("utf-8"))):
        if not isinstance(node, ast.Dict):
            continue
        for key, value in zip(node.keys, node.values, strict=True):
            if isinstance(key, ast.Constant) and key.value == "type":
                if isinstance(value, ast.Constant):
                    found.add(value.value)
                else:
                    assert isinstance(value, ast.Name), ast.unparse(value)
                    found.add(getattr(module, value.id))
    return found - BLOCKS


def test_no_logged_event_is_unknown_to_the_take_in() -> None:
    known = phone_take._TIMED | phone_take._NOTES | phone_take._PC_ONLY
    events = set().union(*(logged(name) for name in WRITERS))
    assert events >= {"start", "learner", "tutor", "card_done_rewrite"}
    assert events - known == set()
