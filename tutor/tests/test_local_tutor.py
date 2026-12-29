# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""scripts/local_tutor.py and local_exam.py: a restart shows, an exam is fair."""

from __future__ import annotations

import asyncio
import json
from pathlib import Path
from typing import TYPE_CHECKING, Any

import httpx
import pytest

if TYPE_CHECKING:
    from types import ModuleType

SCRIPTS = Path(__file__).resolve().parents[2] / "scripts"
SPEC = {
    "about": "The learner must explain the fix.",
    "questions": [
        {
            "id": "why",
            "question": "Why?",
            "cards": ["c"],
            "points": {"a": "A", "b": "B"},
        }
    ],
}


@pytest.fixture
def local(monkeypatch: pytest.MonkeyPatch) -> tuple[ModuleType, ModuleType]:
    """The two scripts, imported as ``local_tutor.sh`` runs them."""
    monkeypatch.syspath_prepend(str(SCRIPTS))
    import local_exam
    import local_tutor

    return local_tutor, local_exam


def test_each_start_has_a_new_catalog_number_and_the_same_key(
    local: tuple[ModuleType, ModuleType],
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    """Else a browser keeps the old subjects, or an open tab finds none."""
    tutor, _ = local
    remote: dict[str, bytes] = {}

    def answer(request: httpx.Request) -> httpx.Response:
        if request.method != "GET":
            remote[request.url.path] = request.content
        return httpx.Response(200, content=remote.get(request.url.path, b"null"))

    client = httpx.Client(transport=httpx.MockTransport(answer))
    for method in ("get", "put", "patch"):
        monkeypatch.setattr(tutor.httpx, method, getattr(client, method))
    starts = iter((b'"key 1"', b'"key 2"'))

    async def seed(_db: str, _subject: str) -> None:
        remote.setdefault("/tutor/e2e.json", next(starts))

    monkeypatch.setattr(tutor.e2e_server, "seed", seed)
    numbers = []
    for now in (1000, 2000):
        remote.clear()  # the emulator starts empty
        monkeypatch.setattr(tutor.time, "time", lambda now=now: now)
        tutor.publish("http://127.0.0.1:1", tmp_path, "s")
        assert remote["/tutor/e2e.json"] == b'"key 1"'
        numbers.append(json.loads(remote["/tutor/v1-e2e/rev.json"])["catalog"])
    assert numbers == [1000, 2000]


def test_exam_passes_on_every_point_and_nothing_false(
    local: tuple[ModuleType, ModuleType],
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    """Points add up over the answers; a false claim holds the pass back."""
    _, exam_module = local
    spec: dict[str, Any] = {**SPEC, "result_file": str(tmp_path / "result.json")}
    exam = exam_module.Exam(spec, tmp_path / "exam.json", tmp_path, {})
    grades = iter(
        (
            {"met": ["a"], "wrong": '""', "reply": "And?"},
            {"met": ["b"], "wrong": "no", "reply": "Sure?"},
            {"met": [], "wrong": "", "reply": "Yes."},
        )
    )

    async def grade(_qid: str, _text: str) -> dict[str, Any]:
        return next(grades)

    monkeypatch.setattr(exam, "grade", grade)
    passed = [asyncio.run(exam.answer("why", "x"))[0]["passed"] for _ in range(3)]
    assert passed == [False, False, True]
    assert json.loads((tmp_path / "result.json").read_text())["passed"] == ["why"]
    again = exam_module.Exam(spec, tmp_path / "exam.json", tmp_path, {})
    assert again.kept["why"]["met"] == ["a", "b"]
