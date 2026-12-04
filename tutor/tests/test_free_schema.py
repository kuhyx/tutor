# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A free turn with no valid structured output: re-asked once, never filed.

Board entries ``tutor:b84ee7b3ef`` / ``tutor:494a1fefa4``: the free model
failed the CLI's StructuredOutput retries; a resend went through.
"""

from __future__ import annotations

import asyncio
import json
from typing import TYPE_CHECKING, Any

import pytest

from tutor import backend_mode, free_backend, free_schema, model_fault
from tutor.engine import Engine
from tutor.relay.errors import RequestError
from tutor.session import SessionError
from tutor.store import Store
from tutor.tests._cur import T0, card, make_ctx, module, subject
from tutor.tests._fakes import FakeSession, ManualClock, turn

if TYPE_CHECKING:
    from collections.abc import Iterator
    from pathlib import Path

    from tutor.session import TutorSession
    from tutor.tests.conftest import FaultRig

DETAIL = (
    "model error: error_max_structured_output_retries ['Failed to provide valid"
    " structured output after 5 attempts — last StructuredOutput call: "
    + "x" * 300
    + "'] None"
)


def _fail() -> SessionError:
    return SessionError(DETAIL)


@pytest.fixture
def free() -> Iterator[None]:
    token = backend_mode.FREE.set(True)
    yield
    backend_mode.FREE.reset(token)


def _ask(fake: FakeSession) -> tuple[Any, list[dict[str, Any]]]:
    rows: list[dict[str, Any]] = []
    got = asyncio.run(free_schema.ask(fake, "my answer", rows.append))
    return got, rows


def test_the_code_is_the_free_gateways() -> None:
    assert free_schema.CODE == free_backend.CODE


@pytest.mark.usefixtures("free")
def test_one_schema_failure_is_re_asked_with_the_fields() -> None:
    fake = FakeSession(_fail(), turn("Here it is."))
    (got, _), rows = _ask(fake)
    assert got.message == "Here it is."
    assert fake.prompts[1].startswith(free_schema.CORRECTIVE)
    assert fake.prompts[1].endswith("my answer")
    assert '"check": null' in free_schema.CORRECTIVE
    assert "check_result" in free_schema.CORRECTIVE
    assert rows == [
        {"type": "error", "kind": free_schema.MARK, "attempt": 1, "detail": DETAIL}
    ]  # the whole detail, not the board's 120 characters


@pytest.mark.usefixtures("free")
def test_two_schema_failures_end_as_free_unavailable() -> None:
    fake = FakeSession(_fail(), _fail())
    with pytest.raises(RequestError) as caught:
        _ask(fake)
    assert caught.value.code == free_backend.CODE
    assert caught.value.retry


@pytest.mark.usefixtures("free")
def test_another_free_failure_is_not_re_asked() -> None:
    fake = FakeSession(SessionError("model error: error_during_execution"))
    with pytest.raises(SessionError):
        _ask(fake)
    assert len(fake.prompts) == 1


NO_OUTPUT = "no structured output; text was: 'plain prose'"


@pytest.mark.usefixtures("free")
def test_a_free_turn_with_no_structured_output_is_re_asked() -> None:
    fake = FakeSession(SessionError(NO_OUTPUT), turn("Here it is."))
    (got, _), rows = _ask(fake)
    assert got.message == "Here it is."
    assert fake.prompts[1].startswith(free_schema.CORRECTIVE)
    assert rows[0]["detail"] == NO_OUTPUT


def test_claude_with_no_structured_output_is_not_re_asked() -> None:
    fake = FakeSession(SessionError(NO_OUTPUT), turn("never"))
    with pytest.raises(SessionError):
        _ask(fake)
    assert len(fake.prompts) == 1


def test_a_free_no_output_failure_is_not_filed(fault: FaultRig) -> None:
    token = backend_mode.FREE.set(True)
    try:
        fault.monitor.failed(SessionError(NO_OUTPUT))
    finally:
        backend_mode.FREE.reset(token)
    assert not (fault.spool / "tutor.jsonl").exists()


def test_claude_schema_failure_is_not_re_asked() -> None:
    fake = FakeSession(_fail(), turn("never"))
    with pytest.raises(SessionError):
        _ask(fake)
    assert len(fake.prompts) == 1


def test_a_free_schema_failure_is_not_filed(fault: FaultRig) -> None:
    token = backend_mode.FREE.set(True)
    try:
        fault.monitor.failed(_fail())
    finally:
        backend_mode.FREE.reset(token)
    assert not (fault.spool / "tutor.jsonl").exists()
    fault.monitor.failed(_fail())  # Claude's is still a fault
    lines = (fault.spool / "tutor.jsonl").read_text().splitlines()
    assert [json.loads(line)["kind"] for line in lines] == [model_fault.ERROR_KIND]


@pytest.mark.usefixtures("free")
def test_the_engine_logs_the_error_row_and_shows_the_reply(tmp_path: Path) -> None:
    ctx, _ = make_ctx(tmp_path)
    subject(
        ctx, modules=[module("a", status="ready", cards=1)], found={"c0": card("a", 0)}
    )
    fake = FakeSession(turn("Thing 0."), _fail(), turn("Thing 0, again."))

    def factory(prompt: str) -> TutorSession:
        del prompt
        return fake

    engine = Engine(
        store=Store(tmp_path), now=ManualClock(T0 / 1000), session_factory=factory
    )
    asyncio.run(engine.start(subject="car"))
    asyncio.run(engine.reply("hm"))
    path = tmp_path / "sessions" / f"{engine.session_id}.jsonl"
    rows = [json.loads(line) for line in path.read_text().splitlines()]
    kinds = [r["type"] for r in rows]
    assert kinds.count("error") == 1
    assert kinds.index("error") < len(kinds) - 1
    assert engine.state()["messages"][-1]["text"] == "Thing 0, again."
