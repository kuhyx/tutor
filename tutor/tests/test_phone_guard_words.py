# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The phone's own word unlocks no guard; its sync says why it fails."""

from __future__ import annotations

import asyncio
from typing import TYPE_CHECKING, Any

from crdt_sync import E2eLockedError, E2eWrongPassphraseError

from tutor import codes
from tutor.curriculum import eventlog
from tutor.curriculum.fold import fold
from tutor.phone import session, subject_sync, sync as phone_sync, uplink
from tutor.phone.relay import PC_KINDS
from tutor.tests._fake_rtdb import ROOT
from tutor.tests.test_phone_sync import LOGIN, SID, database, phone

if TYPE_CHECKING:
    from pathlib import Path

PC, PHONE = "pc", "phone"


def event(n: int, kind: str, dev: str, **more: Any) -> dict[str, Any]:
    raw = {"k": kind, "at": n * 1000, "s": "car", "c": "c1", **more}
    clean = eventlog.parse(dev, eventlog.ulid(n * 1000), raw)
    assert clean is not None
    return clean


def from_phone(n: int, kind: str) -> dict[str, Any]:
    """An event as it reaches the PC from the phone."""
    raw = {"dev": PHONE, "eid": "x", "k": kind, "at": n * 1000}
    return event(n, kind, PHONE, **phone_sync._upload(raw | {"s": "car", "c": "c1"}))


def counted(*events: dict[str, Any]) -> tuple[bool, bool]:
    """(a guard counts the card, the PC still has to check it)."""
    folded = fold(events)
    return "c1" in folded.pc_taught_ids("car"), folded.card("car", "c1").unchecked


def test_a_card_taught_on_the_phone_alone_counts_for_no_guard() -> None:
    taught, checked = from_phone(1, "taught"), from_phone(2, "checked")
    assert counted(taught, checked) == (False, True)
    assert "c1" in fold([taught]).taught_ids("car")  # not taught a second time
    assert counted(taught, event(3, "checked", PC)) == (True, False)
    assert counted(taught, event(3, "taught", PC)) == (True, False)
    assert counted(taught, event(3, "unchecked", PC)) == (False, True)


def test_the_phone_takes_nothing_back_from_the_pc() -> None:
    mine = event(1, "taught", PC)
    assert counted(mine, from_phone(2, "taught")) == (True, False)
    open_ = event(2, "unchecked", PC, src="free")
    assert counted(mine, open_, from_phone(3, "checked")) == (True, True)


def test_drills_and_reopening_need_the_pc() -> None:
    assert {"drill_next", "drill_answer"} <= PC_KINDS


def test_the_small_model_says_what_was_filler() -> None:
    assert "low_effort" in session.GRADING_FORM["required"]
    small = {"message": "m", "question": "q", "is_check": False}
    assert not session.full_turn(small, "c", graded=False)["low_effort"]
    small["low_effort"] = True
    assert session.full_turn(small, "c", graded=False)["low_effort"]


def test_a_missing_login_has_its_own_kind() -> None:
    kind = codes.kind_of("claude_unavailable", codes.NOT_LOGGED_IN)
    assert kind == "claude_login"
    assert kind in codes.OUTAGE_KINDS


def test_status_says_why_the_sync_failed(tmp_path: Path) -> None:
    sync = phone(tmp_path, database())
    assert sync.status()["error"] is None
    sync.log_in(uplink.Login.parse(LOGIN | {"expires_at_ms": 1}))
    assert not asyncio.run(sync.sync())
    assert sync.status()["error"] == "login_expired"
    sync.log_in(uplink.Login.parse(LOGIN | {"key": None, "passphrase": "no"}))
    assert not asyncio.run(sync.sync())
    assert sync.status()["error"] == "sync_failed"  # no header to unlock
    assert subject_sync._code(E2eWrongPassphraseError("x")) == "wrong_passphrase"
    assert subject_sync._code(E2eLockedError("x")) == "locked"


def test_status_counts_the_lines_the_pc_refused(tmp_path: Path) -> None:
    fake = database()
    sync = phone(tmp_path, fake)
    path = tmp_path / "sessions" / f"{SID}.jsonl"
    path.write_text('{"type":"start"}\n', encoding="utf-8")
    assert asyncio.run(sync.sync())
    dev = sync.relay.w.worker
    fake.set(f"{ROOT}/phone/{dev}/taken/{SID}", {"n": 1, "refused": 1})
    assert asyncio.run(sync.sync())
    status = sync.status()
    assert (status["error"], status["refused"]) == (None, 1)
