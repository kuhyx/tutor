# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Phone mode end to end in one process: the guard, a lesson, the handover."""

from __future__ import annotations

import json
import os
import time
from typing import TYPE_CHECKING

import pytest

from tutor import __main__ as tutor_main
from tutor import carry, leftover, outage, unit_credit
from tutor.clock_events import BlockReady
from tutor.phone import cli, stamp
from tutor.phone.relay import PC_KINDS, handed_over
from tutor.relay.errors import RequestError
from tutor.tests._phone_mode import (
    BEARER,
    MODEL,
    START_KEY,
    Phone,
    SmallModel,
    says,
    serve,
)

if TYPE_CHECKING:
    from collections.abc import Iterator
    from pathlib import Path

ASK = "What does a coil do?"


@pytest.fixture
def small(monkeypatch: pytest.MonkeyPatch) -> SmallModel:
    return SmallModel(monkeypatch)


@pytest.fixture
def phone(tmp_path: Path, small: SmallModel) -> Iterator[Phone]:
    assert small.answers == []
    yield from serve(tmp_path / "data")


def _lines(phone: Phone, sid: str) -> list[dict[str, object]]:
    path = phone.relay.w.publisher.sessions_dir / f"{sid}.jsonl"
    return [json.loads(line) for line in path.read_text("utf-8").splitlines()]


def test_nothing_is_served_without_the_token(phone: Phone) -> None:
    get = phone.client.get
    for path in ("/", "/api/state", "/media/x", "/api/mirror/live"):
        assert get(path).status_code == 401
        assert get(path, headers={"Authorization": "Bearer x"}).status_code == 401
    assert get("/api/state", headers=BEARER).status_code == 200
    evil = {**BEARER, "Host": "evil.example"}  # the PC's own guard still holds
    assert get("/api/state", headers=evil).status_code == 403


def test_a_lesson_on_the_small_model(phone: Phone, small: SmallModel) -> None:
    small.answers = [
        says("A coil is wire.", ASK),
        says("Right.", "Say it in your words.", is_check=True),
        says("Well done.", "More?", verdict="pass", feedback="Good."),
        says("The next card.", "What is it?"),
    ]
    begun = phone.send("session_start", {"subject": "car", "device": "phone"})
    assert begun["ok"], begun
    sid = begun["data"]["session"]
    first = phone.appears(f"sessions/{sid}/msgs")
    first = next(iter(first.values())) if isinstance(first, dict) else first[0]
    assert first["by"] == "phone_model"
    assert phone.send("message", {"session": sid, "text": "It is a wire"})["ok"]
    assert phone.send("message", {"session": sid, "text": "Wire in a loop"})["ok"]
    turns = [e for e in _lines(phone, sid) if e["type"] == "tutor"]
    assert [t["backend"] for t in turns] == ["local"] * 3
    assert turns[1]["turn"]["check"]["question"] == "Say it in your words."
    assert turns[2]["turn"]["check_result"] == {"passed": True, "feedback": "Good."}
    assert turns[2]["turn"]["questions"] == []  # graded: nothing more is asked
    # The rule of every weak model (``weak_model.ends_on_pass``): a typed pass
    # ends the card, and the row says that Claude never checked it.
    assert [t["turn"]["card_done"] for t in turns] == [False, False, True]
    system = small.payloads[-1]["messages"][0]["content"]
    assert "Say it in your words." in system  # what to grade
    assert max(len(json.dumps(p["messages"])) for p in small.payloads) < 6500
    after = phone.send("next", {"session": sid})
    assert after["ok"], after
    sid = after["data"]["session"]  # the next card has a session of its own
    assert phone.send("stop", {"session": sid})["ok"]
    assert [e["type"] for e in _lines(phone, sid)][-1] == "stop"


def test_the_pcs_kinds_are_refused_in_a_plain_sentence(phone: Phone) -> None:
    assert {"mock", "focus_status"} <= PC_KINDS
    assert "session_start" not in PC_KINDS
    refused = phone.send("focus_status", {})
    assert not refused["ok"], refused
    assert refused["reason"] == "needs_pc"
    assert "PC" in refused["error"]


def test_a_free_model_chat_is_refused(phone: Phone) -> None:
    got = phone.send("session_start", {"subject": "car", "free": True})
    assert (got["ok"], got["reason"]) == (False, "needs_pc")
    assert "Free-model" in got["error"]


def test_a_handed_over_session_stays_with_the_pc(
    phone: Phone, small: SmallModel
) -> None:
    small.answers = [says("A coil is wire.", ASK)]
    sid = phone.send("session_start", {"subject": "car", "device": "phone"})["data"][
        "session"
    ]
    portal = phone.client.portal
    assert portal is not None
    phone.settle()
    assert portal.call(phone.relay.hand_over) == sid
    assert _lines(phone, sid)[-1]["type"] == "handover"
    assert phone.node("live") is None or not phone.node("live").get("session")
    assert portal.call(phone.relay.hand_over) is None
    back = phone.send("session_resume", {"session": sid, "device": "phone"})
    assert back["reason"] == "handover"


def test_a_busy_reply_blocks_the_handover(phone: Phone) -> None:
    phone.settle()
    phone.relay.server.current["chat"] = "rid"
    portal = phone.client.portal
    assert portal is not None
    with pytest.raises(RequestError, match="in flight"):
        portal.call(phone.relay.hand_over)
    phone.relay.server.current["chat"] = None


def test_a_start_resumes_todays_open_session(tmp_path: Path, small: SmallModel) -> None:
    root = tmp_path / "data"
    small.answers = [says("A coil is wire.", ASK), says("Go on.", "Why?")]
    run = serve(root)
    sid = next(run).send("session_start", {"subject": "car", "device": "phone"})
    run.close()
    run = serve(root)
    again = next(run)
    assert again.relay.w.engine.session_id == sid["data"]["session"]
    answered = again.send(
        "message", {"session": sid["data"]["session"], "text": "It is a wire"}
    )
    assert answered["ok"], answered
    run.close()


def test_a_start_continues_only_what_was_not_handed_over(tmp_path: Path) -> None:
    path = tmp_path / "s.jsonl"
    assert not handed_over(path)
    path.write_text('{"type":"tutor","x":"handover"}\n{"type":"handover"\n', "utf-8")
    assert not handed_over(path)
    path.write_text('{"type":"stop"}\n{"type":"handover","t":1}\n', "utf-8")
    assert handed_over(path)


def test_the_token_never_reaches_a_child(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv(cli.BEARER_ENV, START_KEY)
    monkeypatch.setenv("ANTHROPIC_API_KEY", "k")
    monkeypatch.setenv("TUTOR_LOCAL_MODEL_URL", "http://pc")
    monkeypatch.setenv("TUTOR_KEY", "/etc/key")
    assert cli.take_env() == START_KEY
    assert cli.BEARER_ENV not in os.environ
    assert "ANTHROPIC_API_KEY" not in os.environ
    assert os.environ["TUTOR_KEY"] == cli.NO_KEY
    assert os.environ["TUTOR_LOCAL_MODEL_URL"] == "http://127.0.0.1:9"


def test_the_phone_writes_no_credit(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("TUTOR_DATA", str(tmp_path))
    monkeypatch.setenv("TUTOR_KEY", "/etc/key")
    monkeypatch.setenv(cli.BEARER_ENV, START_KEY)
    cli.take_env()
    now = time.time()
    earned = BlockReady(1, 60.0, now, 0, 0)
    rows = unit_credit.credit_units([earned], "20261227-100000-aaaa", now=now)
    assert [r["recorded"] for r in rows] == [False]
    assert leftover.pay(tmp_path, now=now) == 0
    assert carry.spend(now=now) is None
    assert not (tmp_path / "ledger.json").exists()


def test_main_needs_a_token_and_a_port(
    monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.setenv("TUTOR_KEY", "/etc/key")
    monkeypatch.setenv("PHONE_MODEL_URL", MODEL)
    monkeypatch.setenv(cli.PORT_ENV, "8779")
    assert tutor_main.TOOLS["phone"].main([]) == 1
    assert cli.BEARER_ENV in capsys.readouterr().err
    served = []
    monkeypatch.setattr(cli.uvicorn, "run", lambda *_a, **kw: served.append(kw))
    monkeypatch.setenv(cli.BEARER_ENV, START_KEY)
    try:
        assert cli.main(["--port", "8780"]) == 0
    finally:
        outage.probe = None
    assert served == [{"host": "127.0.0.1", "port": 8780, "log_level": "warning"}]


def test_every_line_carries_the_monotonic_time(phone: Phone, small: SmallModel) -> None:
    small.answers = [says("A coil is wire.", ASK)]
    sid = phone.send("session_start", {"subject": "car"})["data"]["session"]
    phone.appears(f"sessions/{sid}/msgs")
    lines = _lines(phone, sid)
    assert lines
    assert all(isinstance(e["mono"], float) and e["boot"] for e in lines)
    assert [e["mono"] for e in lines] == sorted(e["mono"] for e in lines)


def test_a_boot_id_that_cannot_be_read_is_made_up(tmp_path: Path) -> None:
    first = stamp.stamper(tmp_path / "none")
    assert first()["boot"] == first()["boot"]
    assert first()["boot"] != stamp.stamper(tmp_path / "none")()["boot"]
