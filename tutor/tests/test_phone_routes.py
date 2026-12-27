# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``/api/phone/*`` on a running phone server."""

from __future__ import annotations

from typing import TYPE_CHECKING

import pytest

from tutor.phone import cli, routes
from tutor.phone.sync import PhoneSync
from tutor.tests._phone_mode import BEARER, Phone, serve
from tutor.tests.test_phone_sync import LOGIN, database

if TYPE_CHECKING:
    from collections.abc import Iterator
    from pathlib import Path

    from tutor.tests._fake_rtdb import FakeRtdb


@pytest.fixture
def fake() -> FakeRtdb:
    return database()


@pytest.fixture
def phone(
    tmp_path: Path, fake: FakeRtdb, monkeypatch: pytest.MonkeyPatch
) -> Iterator[Phone]:
    monkeypatch.setenv("TUTOR_DATA", str(tmp_path))
    monkeypatch.setattr(cli, "PhoneSync", lambda r: PhoneSync(r, fake.client()))
    monkeypatch.setattr(routes.reach, "logged_in", lambda: False)
    monkeypatch.setattr(routes.llama, "ready", lambda: False)
    yield from serve(tmp_path)


def test_status_before_and_after_a_login(phone: Phone) -> None:
    got = phone.client.get("/api/phone/status", headers=BEARER).json()
    assert got["answers"] == "none"
    assert got["live"] is None
    assert got["synced_at"] is None
    assert phone.client.get("/api/phone/status").status_code == 401
    login = phone.client.post("/api/phone/login", json=LOGIN, headers=BEARER)
    assert login.status_code == 200
    handed = phone.client.post("/api/phone/handover", json={}, headers=BEARER)
    assert handed.json() == {"session": None, "synced": True}
    got = phone.client.get("/api/phone/status", headers=BEARER).json()
    assert got["synced_at"]
    assert got["pending"]["events"] == 0


@pytest.mark.parametrize("body", [b"{", b"[1]", b'{"v":1,"database_url":3}'])
def test_a_bad_login_is_refused_without_quoting_it(phone: Phone, body: bytes) -> None:
    kind = {**BEARER, "content-type": "application/json"}
    got = phone.client.post("/api/phone/login", content=body, headers=kind)
    assert got.status_code == 400
    assert got.json() == {"error": "not a usable login"}


def test_handover_without_a_login_is_not_synced(phone: Phone) -> None:
    got = phone.client.post("/api/phone/handover", json={}, headers=BEARER)
    assert got.json() == {"session": None, "synced": False}


def test_no_handover_while_a_reply_is_in_flight(
    phone: Phone, monkeypatch: pytest.MonkeyPatch
) -> None:
    with monkeypatch.context() as patched:  # undone before the server stops
        patched.setattr(phone.relay.inbox, "idle", lambda: False)
        got = phone.client.post("/api/phone/handover", json={}, headers=BEARER)
    assert got.status_code == 409


def test_only_the_apps_own_nodes(phone: Phone) -> None:
    def get(path: str) -> int:
        return phone.client.get(f"/api/phone/node/{path}", headers=BEARER).status_code

    def put(path: str, **kw: object) -> int:
        url = f"/api/phone/node/{path}"
        return phone.client.put(url, headers=BEARER, **kw).status_code

    assert put("prefs/app/theme", json={"value": "dark"}) == 200
    got = phone.client.get("/api/phone/node/prefs/app", headers=BEARER)
    assert got.json() == {"theme": "dark"}
    assert get("subjects/car/plan") == 200
    assert get("session_index") == 200
    assert get("requests") == 404
    assert get("subjects") == 404
    assert put("uploads/u1/c1", json={"value": "x"}) == 200
    assert put("uploads/u1/c1", json={}) == 400
    assert put("subjects/car/meta", json={"value": 1}) == 404
    assert put("prefs/a.b", json={"value": 1}) == 404
