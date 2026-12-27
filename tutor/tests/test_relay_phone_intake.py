# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The PC's side of ``phone/``: take in, pay, then say how far it has it."""

from __future__ import annotations

import asyncio
import json
from typing import TYPE_CHECKING, Any

import pytest

from tutor import phone_index
from tutor.relay.e2e import ROOT
from tutor.relay.phone_intake import PhoneIntake
from tutor.tests._fake_rtdb import FakeRtdb
from tutor.tests._fakes import FakeSession
from tutor.tests._relay_support import request, server, wiring
from tutor.tests.test_carry import at
from tutor.tests.test_engine import make
from tutor.tests.test_phone_take import DEV, paid, sid_at, talk

if TYPE_CHECKING:
    from pathlib import Path


def upload(fake: FakeRtdb, sid: str, lines: list[dict[str, Any]]) -> None:
    for n, line in enumerate(lines, 1):
        fake.set(f"{ROOT}/phone/{DEV}/sessions/{sid}/l{n:05d}", line)


def test_sessions_are_taken_paid_and_acked(tmp_path: Path) -> None:
    t0 = at(24, 10)
    fake, eng = FakeRtdb(), make(tmp_path, FakeSession())
    intake = PhoneIntake(wiring(fake, eng, lambda: t0 + 4000))
    asyncio.run(intake.sync())  # nothing there: nothing done
    assert fake.get(f"{ROOT}/phone") is None
    sid, lines = sid_at(t0, "bbbb"), talk(t0, 90, 90, end="stop")
    upload(fake, sid, lines[:4])
    asyncio.run(intake.sync())
    assert fake.get(f"{ROOT}/phone/{DEV}/taken/{sid}") == {"n": 4}
    upload(fake, sid, lines)
    for _ in range(2):
        asyncio.run(intake.sync())
    assert fake.get(f"{ROOT}/phone/{DEV}/taken/{sid}") == {"n": len(lines)}
    assert paid() == 3


def test_a_held_session_is_paid_later_without_the_phone(tmp_path: Path) -> None:
    t0 = at(24, 10)
    now = [t0 + 450]
    fake, eng = FakeRtdb(), make(tmp_path, FakeSession())
    intake = PhoneIntake(wiring(fake, eng, lambda: now[0]))
    folder = eng.store.root / "sessions"
    folder.mkdir(parents=True, exist_ok=True)
    # The PC's tutor asked and is waiting: that time may still be counted there.
    (folder / f"{sid_at(t0, 'aaaa')}.jsonl").write_text(
        "".join(json.dumps(e) + "\n" for e in talk(t0))
    )
    sid = sid_at(t0 + 60, "bbbb")
    upload(fake, sid, talk(t0 + 60, 120, 120, 120, end="stop"))
    asyncio.run(intake.sync())
    assert paid() == 0
    assert phone_index.read(folder)[sid]["due"]
    fake.set(f"{ROOT}/phone/{DEV}/sessions", None)
    now[0] = t0 + 2000
    for _ in range(2):
        asyncio.run(intake.sync())
    assert paid() == 6
    assert not phone_index.read(folder)[sid]["due"]


class _Ended(Exception):
    """Stops the endless loop."""


def test_a_failed_round_is_logged_and_tried_again(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
    caplog: pytest.LogCaptureFixture,
) -> None:
    intake = PhoneIntake(wiring(FakeRtdb(), make(tmp_path, FakeSession())))
    rounds: list[float] = []

    async def fails() -> None:
        msg = "disk full"
        raise OSError(msg)

    async def sleep(seconds: float) -> None:
        rounds.append(seconds)
        if len(rounds) == 2:
            raise _Ended

    monkeypatch.setattr(intake, "sync", fails)
    monkeypatch.setattr(asyncio, "sleep", sleep)
    with pytest.raises(_Ended):
        asyncio.run(intake.run())
    assert len(rounds) == 2
    assert "disk full" in caplog.text


def test_resume_takes_the_handed_over_session_in_first(tmp_path: Path) -> None:
    t0 = at(24, 10)
    fake, eng = FakeRtdb(), make(tmp_path, FakeSession())
    w = wiring(fake, eng, lambda: t0 + 200)
    lanes = server(w)
    lanes.before_resume = PhoneIntake(w).before_resume
    sid, lines = sid_at(t0, "bbbb"), talk(t0, 90, 100, end="handover")
    lines[0]["card"] = eng.deck[0].id
    body = {"session": sid}

    def resume(rid: str) -> dict[str, Any]:
        req = request("session_resume", body, created=int((t0 + 200) * 1000))
        result = asyncio.run(lanes.serve(rid, req, "chat"))
        assert result is not None
        return result

    upload(fake, sid, lines[:3])
    asyncio.run(PhoneIntake(w).sync())
    upload(fake, sid, lines)  # the rest arrives just before the resume
    assert resume("r1")["ok"]
    assert fake.get(f"{ROOT}/phone/{DEV}/taken/{sid}") == {"n": len(lines)}
    assert eng.session_id == sid


def test_resume_goes_on_when_the_take_in_fails_or_is_not_needed(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
    caplog: pytest.LogCaptureFixture,
) -> None:
    eng = make(tmp_path, FakeSession())
    intake = PhoneIntake(wiring(FakeRtdb(), eng))
    rounds: list[str] = []

    async def fails() -> None:
        rounds.append("sync")
        msg = "disk full"
        raise OSError(msg)

    monkeypatch.setattr(intake, "sync", fails)
    folder = eng.store.root / "sessions"
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "20261024-100000-aaaa.jsonl").write_text("")
    asyncio.run(intake.before_resume("20261024-100000-aaaa"))  # the PC's own
    assert rounds == []
    asyncio.run(intake.before_resume("20261024-100000-bbbb"))
    assert rounds == ["sync"]
    assert "disk full" in caplog.text


def test_a_half_done_upload_and_a_lost_answer_pay_once(tmp_path: Path) -> None:
    t0 = at(24, 10)
    fake, eng = FakeRtdb(), make(tmp_path, FakeSession())
    intake = PhoneIntake(wiring(fake, eng, lambda: t0 + 4000))
    sid, lines = sid_at(t0, "bbbb"), talk(t0, 90, 90, end="stop")
    upload(fake, sid, lines)
    fake.set(f"{ROOT}/phone/{DEV}/sessions/{sid}/l00004", None)  # not there yet
    asyncio.run(intake.sync())
    assert fake.get(f"{ROOT}/phone/{DEV}/taken/{sid}") == {"n": 3}
    upload(fake, sid, lines)
    asyncio.run(intake.sync())
    text = (eng.store.root / "sessions" / f"{sid}.jsonl").read_text()
    assert paid() == 3
    fake.set(f"{ROOT}/phone/{DEV}/taken", None)  # the answer never got through
    asyncio.run(intake.sync())
    assert fake.get(f"{ROOT}/phone/{DEV}/taken/{sid}") == {"n": len(lines)}
    assert (eng.store.root / "sessions" / f"{sid}.jsonl").read_text() == text
    assert paid() == 3
