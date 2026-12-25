# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
from __future__ import annotations

import subprocess
from typing import Any

import pytest

from tutor import coach_program
from tutor.relay.errors import RequestError
from tutor.tests import _fake_coach as fake

QUESTION = {"ask": {"system": "s", "prompt": "p", "schema": {"type": "object"}}}


def test_a_call_sends_its_arguments_and_gives_the_result() -> None:
    fake.install({"skill": [{"result": "Bądź krótki."}], "log": [{"result": None}]})
    assert coach_program.call("skill") == "Bądź krótki."
    assert coach_program.call("log", {"slug": "a"}) is None
    assert fake.heard() == [[["call", "skill"], {}], [["call", "log"], {"slug": "a"}]]


def test_the_program_asks_the_callers_model() -> None:
    fake.install({"check": [QUESTION, QUESTION, {"result": "ok"}]})
    asked: list[Any] = []

    def ask(system: str, prompt: str, schema: dict[str, Any]) -> dict[str, Any]:
        asked.append((system, prompt, schema))
        if len(asked) > 1:
            msg = "limit"
            raise RequestError(msg, code="claude_unavailable")
        return {"verdict": "pass"}

    assert coach_program.call("check", {}, ask) == "ok"
    assert asked == [("s", "p", {"type": "object"})] * 2
    answers = fake.heard()[0][2:]
    assert answers[0] == {"answer": {"verdict": "pass"}}
    assert "limit" in answers[1]["error"]


def test_a_question_without_a_model_is_refused() -> None:
    fake.install({"check": [QUESTION, {"result": "ok"}]})
    assert coach_program.call("check") == "ok"
    assert "no model" in fake.heard()[0][2]["error"]


@pytest.mark.parametrize(
    ("kind", "error"),
    [
        ("lookup", LookupError),
        ("os", OSError),
        ("value", ValueError),
        ("other", RuntimeError),
    ],
)
def test_an_error_line_is_raised(kind: str, error: type[Exception]) -> None:
    fake.install({"fetch": [{"error": {"kind": kind, "message": "why"}}]})
    with pytest.raises(error, match="why"):
        coach_program.call("fetch")


def test_a_program_that_says_nothing(monkeypatch: pytest.MonkeyPatch) -> None:
    fake.install({"due": ["wait"], "clusters": ["die"]})
    monkeypatch.setattr(coach_program, "SILENT_S", 0.3)
    with pytest.raises(TimeoutError, match="due gave no answer"):
        coach_program.call("due")
    monkeypatch.setattr(coach_program, "SILENT_S", 60.0)
    with pytest.raises(RuntimeError, match="exit 3"):
        coach_program.call("clusters")


def test_a_program_that_has_ended_is_no_broken_pipe() -> None:
    with subprocess.Popen(["/bin/true"], stdin=subprocess.PIPE, text=True) as run:
        run.wait()
        assert run.stdin is not None
        coach_program._send(run.stdin, {"a": 1})
        assert run.stdin.closed


def test_a_missing_program_is_a_worker_error() -> None:
    with pytest.raises(RequestError, match="not installed") as caught:
        coach_program.call("skill")
    assert caught.value.code == "worker_error"
