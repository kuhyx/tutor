# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The PC's side of ``phone/``: take in, pay, then say how far it has it."""

from __future__ import annotations

import asyncio
import json
from typing import TYPE_CHECKING, Any

import pytest

from tutor import continuing, feedback, phone_index, resume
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
    assert fake.get(f"{ROOT}/phone/{DEV}/taken/{sid}") == {"n": 4, "refused": 0}
    upload(fake, sid, lines)
    for _ in range(2):
        asyncio.run(intake.sync())
    assert fake.get(f"{ROOT}/phone/{DEV}/taken/{sid}") == {
        "n": len(lines),
        "refused": 0,
    }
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
    assert fake.get(f"{ROOT}/phone/{DEV}/taken/{sid}") == {
        "n": len(lines),
        "refused": 0,
    }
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
    assert fake.get(f"{ROOT}/phone/{DEV}/taken/{sid}") == {"n": 3, "refused": 0}
    upload(fake, sid, lines)
    asyncio.run(intake.sync())
    text = (eng.store.root / "sessions" / f"{sid}.jsonl").read_text()
    assert paid() == 3
    fake.set(f"{ROOT}/phone/{DEV}/taken", None)  # the answer never got through
    asyncio.run(intake.sync())
    assert fake.get(f"{ROOT}/phone/{DEV}/taken/{sid}") == {
        "n": len(lines),
        "refused": 0,
    }
    assert (eng.store.root / "sessions" / f"{sid}.jsonl").read_text() == text
    assert paid() == 3


def test_unsealed_uploads_are_neither_taken_nor_paid(tmp_path: Path) -> None:
    t0 = at(24, 10)
    fake, eng = FakeRtdb(), make(tmp_path, FakeSession())
    intake = PhoneIntake(wiring(fake, eng, lambda: t0 + 4000))
    sid, lines = sid_at(t0, "bbbb"), talk(t0, 90, 90, end="stop")
    for n, line in enumerate(lines, 1):
        fake.raw_set(f"{ROOT}/phone/{DEV}/sessions/{sid}/l{n:05d}", line)
    fake.raw_set(f"{ROOT}/phone/{DEV}/subjects/coils/u1", {"new": True})
    asyncio.run(intake.sync())
    assert paid() == 0
    assert not (eng.store.root / "sessions" / f"{sid}.jsonl").exists()
    assert fake.get(f"{ROOT}/phone/{DEV}/taken") is None


def test_clear_fields_beside_a_sealed_line_are_ignored(tmp_path: Path) -> None:
    t0 = at(24, 10)
    fake, eng = FakeRtdb(), make(tmp_path, FakeSession())
    intake = PhoneIntake(wiring(fake, eng, lambda: t0 + 4000))
    sid, lines = sid_at(t0, "bbbb"), talk(t0, 90, end="stop")
    upload(fake, sid, lines)
    path = f"{ROOT}/phone/{DEV}/sessions/{sid}/l00003"
    fake.raw_set(path, {**fake.raw_get(path), "t": t0 + 600})
    asyncio.run(intake.sync())
    text = (eng.store.root / "sessions" / f"{sid}.jsonl").read_text()
    assert str(t0 + 600) not in text


def test_a_session_the_phone_still_teaches_is_not_resumed(tmp_path: Path) -> None:
    t0 = at(24, 10)
    fake, eng = FakeRtdb(), make(tmp_path, FakeSession())
    w = wiring(fake, eng, lambda: t0 + 4000)
    lanes, intake = server(w), PhoneIntake(w)
    sid, lines = sid_at(t0, "bbbb"), talk(t0, 90, 90)
    lines[0]["card"] = eng.deck[0].id
    upload(fake, sid, lines)
    asyncio.run(intake.sync())
    folder = eng.store.root / "sessions"
    path = folder / f"{sid}.jsonl"
    for kind in ("session_resume", "follow_up_open"):
        req = request(kind, {"session": sid}, created=int((t0 + 4000) * 1000))
        result = asyncio.run(lanes.serve(kind, req, "chat"))
        assert result is not None
        assert not result["ok"]
    assert not eng.resume_path(path)
    assert continuing.open_session(folder, "automation", {}) is None
    state = resume.replay(path)
    assert state is not None
    assert state.phone is not None
    assert not state.phone.own  # nothing of the PC's went in


def test_refused_turns_are_reported_once(tmp_path: Path) -> None:
    t0 = at(24, 10)
    fake, eng = FakeRtdb(), make(tmp_path, FakeSession())
    intake = PhoneIntake(wiring(fake, eng, lambda: t0 + 4000))
    sid, lines = sid_at(t0, "bbbb"), talk(t0, 90, 90, end="stop")
    upload(fake, sid, lines[:4])
    asyncio.run(intake.sync())
    with (eng.store.root / "sessions" / f"{sid}.jsonl").open("a") as handle:
        handle.write(json.dumps({"type": "resume", "t": t0 + 100}) + "\n")
    upload(fake, sid, lines[:5])
    asyncio.run(intake.sync())
    upload(fake, sid, lines)
    asyncio.run(intake.sync())
    found = [
        e for e in feedback.load() if str(e.get("phone_session", "")).startswith(sid)
    ]
    assert len(found) == 1
    assert "the PC went on with it" in found[0]["text"]


def test_the_phone_is_told_how_many_lines_were_refused(tmp_path: Path) -> None:
    t0 = at(24, 10)
    fake, eng = FakeRtdb(), make(tmp_path, FakeSession())
    intake = PhoneIntake(wiring(fake, eng, lambda: t0 + 4000))
    sid, lines = sid_at(t0, "bbbb"), [*talk(t0, 90), {"type": "surprise"}]
    upload(fake, sid, lines)
    asyncio.run(intake.sync())
    taken = f"{ROOT}/phone/{DEV}/taken/{sid}"
    assert fake.get(taken) == {"n": len(lines), "refused": 1}
    upload(fake, sid, [*lines, {"type": "surprise"}])
    asyncio.run(intake.sync())
    assert fake.get(taken) == {"n": len(lines) + 1, "refused": 2}


def test_the_phones_note_of_an_unpaid_minute_is_no_refusal(
    tmp_path: Path, caplog: pytest.LogCaptureFixture
) -> None:
    """Counted, it would keep every honest lesson in the database for good."""
    t0 = at(24, 10)
    fake, eng = FakeRtdb(), make(tmp_path, FakeSession())
    intake = PhoneIntake(wiring(fake, eng, lambda: t0 + 4000))
    sid, lines = sid_at(t0, "bbbb"), talk(t0, 90, 90, end="stop")
    note = {"type": "credit", "recorded": False, "error": "signing key unreadable"}
    lines.insert(4, note)
    upload(fake, sid, lines)
    for _ in range(2):
        asyncio.run(intake.sync())
    taken = f"{ROOT}/phone/{DEV}/taken/{sid}"
    assert fake.get(taken) == {"n": len(lines), "refused": 0}
    assert paid() == 3  # by the PC, once
    assert "kept aside" not in caplog.text
    upload(fake, sid, [*lines, note | {"recorded": True}])  # no phone writes this
    asyncio.run(intake.sync())
    assert fake.get(taken) == {"n": len(lines) + 1, "refused": 1}
    assert "1 lines kept aside" in caplog.text


def test_a_done_card_the_phone_still_teaches_takes_no_follow_up(
    tmp_path: Path,
) -> None:
    t0 = at(24, 10)
    fake, eng = FakeRtdb(), make(tmp_path, FakeSession())
    w = wiring(fake, eng, lambda: t0 + 4000)
    lanes, intake = server(w), PhoneIntake(w)
    sid, lines = sid_at(t0, "bbbb"), talk(t0, 90, 90)
    lines[0]["card"] = eng.deck[0].id
    done = {"type": "card_done_manual", "card": eng.deck[0].id, "done": True}
    upload(fake, sid, [*lines, done | {"t": t0 + 200}])
    asyncio.run(intake.sync())
    state = resume.replay(eng.store.root / "sessions" / f"{sid}.jsonl")
    assert state is not None
    assert state.conversation.card_done
    req = request("follow_up_open", {"session": sid}, created=int((t0 + 4000) * 1000))
    result = asyncio.run(lanes.serve("follow_up_open", req, "chat"))
    assert result is not None
    assert not result["ok"]
    assert "the phone still teaches" in str(result)


def test_bare_values_and_a_locked_key_take_nothing(tmp_path: Path) -> None:
    t0 = at(24, 10)
    fake, eng = FakeRtdb(), make(tmp_path, FakeSession())
    w = wiring(fake, eng, lambda: t0 + 4000)
    sid = sid_at(t0, "bbbb")
    fake.raw_set(f"{ROOT}/phone/{DEV}/sessions/{sid}/l00001", "start")
    asyncio.run(PhoneIntake(w).sync())
    upload(fake, sid, talk(t0, 90))
    w.rtdb.sealer = None
    asyncio.run(PhoneIntake(w).sync())
    assert not (eng.store.root / "sessions" / f"{sid}.jsonl").exists()
