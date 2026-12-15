# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The tutor asks for a change to the app itself: a board record, a notice."""

from __future__ import annotations

import asyncio
import datetime as dt
import json
from typing import TYPE_CHECKING

import pytest

from tutor import app_change, card_requests, codes
from tutor.card_requests import CardEdit
from tutor.curriculum.errors import RequestError
from tutor.engine import Engine
from tutor.store import Store
from tutor.tests._cur import T0, card, make_ctx, module, subject
from tutor.tests._fakes import FakeSession, ManualClock, turn

if TYPE_CHECKING:
    from pathlib import Path

NOW = dt.datetime(2026, 12, 15, 18, 32, 53, tzinfo=dt.UTC)
CHANGE = "Show the mnemonic above the front, before the answer is revealed"
# The contract record's keys (todoImplementer contracts/app-error.schema.json).
REQUIRED = {"app", "repo", "signature", "kind", "message", "count"}
REQUIRED |= {"first_seen", "last_seen", "build"}
ALLOWED = REQUIRED | {"top_frame", "version_name", "detail", "open"}


def _ask(folder: Path | None, session: str = "s1", text: str = CHANGE) -> str:
    ask = app_change.Ask(
        text=text,
        reason="the learner ignores it",
        learner='I ignore the "mnemonic"; show it first',
        session=session,
        subject="mail",
        card="dkim-what",
    )
    return app_change.request(ask, now=NOW, folder=folder)


def _board(folder: Path) -> list[dict[str, object]]:
    found = json.loads((folder / "tutor-requests.json").read_text())
    assert found["version"] == 1
    return list(found["errors"])


def test_a_request_is_one_contract_record_for_the_board(tmp_path: Path) -> None:
    folder = tmp_path / "app-errors"
    assert _ask(folder) == f"App change requested: {CHANGE}"
    [rec] = _board(folder)
    assert REQUIRED <= rec.keys() <= ALLOWED
    assert rec["app"] == "tutor-requests"
    assert rec["repo"] == "kuhyx/tutor"
    assert rec["kind"] == "request.app"
    assert rec["message"] == CHANGE
    assert str(rec["signature"]).startswith("app-")
    assert rec["first_seen"] == rec["last_seen"] == "2026-12-15T18:32:53+00:00"
    assert rec["open"] is True
    detail = str(rec["detail"])
    assert "verbatim: \"I ignore the 'mnemonic'; show it first\"" in detail
    assert "Session s1, card mail/dkim-what" in detail
    assert not list(folder.glob("*.tmp"))
    [row] = [json.loads(x) for x in app_change.history_path().read_text().splitlines()]
    assert row["filed"] is True


def test_records_add_up_and_a_repeat_is_filed_once(tmp_path: Path) -> None:
    folder = tmp_path / "app-errors"
    _ask(folder)
    assert _ask(folder).startswith("App change already requested")
    _ask(folder, text="Put the Hint button left of Send")
    assert len(_board(folder)) == 2


def test_a_session_makes_at_most_three(tmp_path: Path) -> None:
    folder = tmp_path / "app-errors"
    for n in range(app_change.PER_SESSION):
        _ask(folder, text=f"change number {n}")
    with pytest.raises(RequestError, match="at most 3"):
        _ask(folder, text="one too many")
    _ask(folder, session="s2", text="one too many")
    assert len(_board(folder)) == app_change.PER_SESSION + 1


def test_an_empty_change_is_refused(tmp_path: Path) -> None:
    with pytest.raises(RequestError, match="needs `text`"):
        _ask(tmp_path, text="   ")
    assert not app_change.history_path().exists()


def test_a_scratch_run_files_nothing(tmp_path: Path) -> None:
    assert not app_change.model_fault.live_process()  # tests set TUTOR_DATA
    _ask(None)
    assert not app_change.board_dir().exists()
    [row] = [json.loads(x) for x in app_change.history_path().read_text().splitlines()]
    assert row["filed"] is False


def test_a_broken_board_file_is_replaced(tmp_path: Path) -> None:
    folder = tmp_path / "app-errors"
    folder.mkdir()
    (folder / "tutor-requests.json").write_text("{not json")
    _ask(folder)
    assert len(_board(folder)) == 1


def test_app_is_an_op_of_the_schema() -> None:
    assert "app" in card_requests.SCHEMA["items"]["properties"]["op"]["enum"]
    [edit] = card_requests.parse([{"op": "app", "text": CHANGE}])
    assert edit == CardEdit("app", text=CHANGE)
    assert codes.APP_CHANGE in codes.NOTICE_KIND


def _engine(root: Path, fake: FakeSession) -> Engine:
    ctx, _ = make_ctx(root)
    found = {f"c{i}": card("a", i) for i in range(5)}
    subject(ctx, modules=[module("a", status="ready", cards=5)], found=found)
    return Engine(
        store=Store(root), now=ManualClock(T0 / 1000), session_factory=lambda _p: fake
    )


def test_the_tutor_requests_a_change_mid_session(tmp_path: Path) -> None:
    ask = CardEdit("app", text=CHANGE, reason="pronounced mnemonic")
    other = CardEdit("remove", card="c2")  # a deck edit in the same turn
    fake = FakeSession(
        turn("What do you know about thing 0?"),
        turn("I asked for that change.", card_edits=(ask, other)),
    )
    engine = _engine(tmp_path, fake)
    asyncio.run(engine.start(subject="car"))
    asyncio.run(engine.reply("please show the mnemonic first"))

    last = engine.messages[-1]
    assert last["notices"][0] == f"App change requested: {CHANGE}"
    assert last["notice_kinds"] == ["app_change", "removed"]
    [row] = [json.loads(x) for x in app_change.history_path().read_text().splitlines()]
    assert row["learner"] == "please show the mnemonic first"
    assert row["card"] == "c0"
    assert row["subject"] == "car"
    assert row["session"] == engine.session_id


def test_a_refused_request_is_told_to_the_tutor(tmp_path: Path) -> None:
    fake = FakeSession(
        turn(), turn("Asking.", card_edits=(CardEdit("app"),)), turn("Understood.")
    )
    engine = _engine(tmp_path, fake)
    asyncio.run(engine.start(subject="car"))
    asyncio.run(engine.reply("change the app"))
    assert "notices" not in engine.messages[-1]
    asyncio.run(engine.reply("ok"))
    note = str(fake.prompts[-1])
    assert "card_edits refused" in note
    assert "app: app needs `text`" in note
