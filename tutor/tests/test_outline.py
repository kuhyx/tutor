# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A module is drafted as an outline, then one call per card, in outline order."""

from __future__ import annotations

import re
from pathlib import Path
import threading
from typing import Any

from tutor.curriculum import outline
from tutor.curriculum.draft_prompt import CARDS_SCHEMA

_ASKED = re.compile(r"Write ONLY card `([^`]+)`")


class Drafter:
    """Answers the outline with ``planned``, each card call with its card."""

    def __init__(self, planned: object) -> None:
        self.planned = planned
        self.calls: list[tuple[str, str, dict[str, Any]]] = []
        self.lock = threading.Lock()

    def __call__(
        self, system: str, prompt: str, schema: dict[str, Any]
    ) -> dict[str, Any]:
        with self.lock:
            self.calls.append((system, prompt, schema))
        if schema is outline.OUTLINE_SCHEMA:
            return {"cards": self.planned}
        hit = _ASKED.search(prompt)
        assert hit is not None
        cid = hit[1]
        if cid == "two":  # an extra card in the answer is not kept
            return {"cards": [{"id": cid}, {"id": "extra"}]}
        if cid == "none":
            return {"cards": "junk"}
        return {"cards": [{"id": cid, "front": f"{cid}?"}]}


def test_outline_then_one_call_per_card_in_order() -> None:
    planned = [
        {"id": "one", "front": "What is one?"},
        {"id": "two", "front": "What is two?"},
        {"id": "one", "front": "A repeated id"},
        {"id": " ", "front": "No id"},
        "junk",
        {"id": "none", "front": "Answered with junk"},
        {"id": "late", "front": "Over the limit"},
    ]
    model = Drafter(planned)
    got = outline.draft(model, "SYS", "MODULE", 3)
    assert got == [{"id": "one", "front": "one?"}, {"id": "two"}]
    first, *cards = model.calls
    assert first == ("SYS", "MODULE" + outline.OUTLINE, outline.OUTLINE_SCHEMA)
    assert len(cards) == 3  # one, two, none: the limit cuts "late"
    for system, prompt, schema in cards:
        assert (system, schema) == ("SYS", CARDS_SCHEMA)
        assert prompt.startswith("MODULE\n\nSTEP 2 OF 2")
        assert "- one: What is one?\n- two: What is two?\n- none:" in prompt
        assert "late" not in prompt


def test_an_empty_outline_writes_no_card() -> None:
    model = Drafter("none")
    assert outline.draft(model, "SYS", "MODULE", 12) == []
    assert len(model.calls) == 1


def test_the_real_draft_tier_outlines_at_high(tmp_path: Path) -> None:
    from tutor.curriculum import modelcall
    from tutor.curriculum.context import Context
    from tutor.tiers import OUTLINE

    assert (OUTLINE.model, OUTLINE.effort) == ("claude-fable-5-2", "high")
    live = Context(tmp_path, device="d").drafting()
    assert live.planner() is modelcall.ask_outline
    repeat = Context(tmp_path, device="d")  # a regeneration stays on its tier
    assert repeat.planner() is modelcall.ask_repeat
    fake = Drafter([])
    assert Context(tmp_path, model=fake, device="d").planner() is fake
    assert Context(tmp_path, outline=fake, device="d").drafting().planner() is fake


def test_the_outline_can_have_its_own_model() -> None:
    plan, write = Drafter([{"id": "a", "front": "A?"}]), Drafter([])
    assert outline.draft(write, "SYS", "MODULE", 12, plan) == [
        {"id": "a", "front": "a?"}
    ]
    assert [c[2] for c in plan.calls] == [outline.OUTLINE_SCHEMA]
    assert [c[2] for c in write.calls] == [CARDS_SCHEMA]
