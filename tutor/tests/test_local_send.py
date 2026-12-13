# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The desktop page's fast Send: written to RTDB and queued at once."""

from __future__ import annotations

import asyncio
from types import SimpleNamespace
from typing import TYPE_CHECKING, Any

from starlette.applications import Starlette
from starlette.testclient import TestClient

from tutor.relay import local_send
from tutor.relay.inbox import Inbox
from tutor.relay.rtdb import RtdbError
from tutor.tests._fake_rtdb import FakeRtdb
from tutor.tests._relay_support import RIDS, engine, request, server, wiring

if TYPE_CHECKING:
    from pathlib import Path

    import pytest

STOP = {"session": "20200101-000000-abcd"}


def _relay(tmp_path: Path, fake: FakeRtdb) -> Any:
    eng, _ = engine(tmp_path)
    w = wiring(fake, eng)
    box = Inbox(w, server(w))
    return SimpleNamespace(w=w, inbox=box, server=box.server)


def test_accept_writes_and_queues_without_the_echo(tmp_path: Path) -> None:
    fake = FakeRtdb()
    relay = _relay(tmp_path, fake)
    req = {**request("stop", STOP), "created": {".sv": "timestamp"}}

    async def go() -> tuple[int, dict[str, Any]]:
        try:
            return await local_send.accept(relay, RIDS[0], req)
        finally:
            await relay.w.rtdb.aclose()

    assert asyncio.run(go()) == (202, {"rid": RIDS[0]})
    assert fake.get(f"tutor/v1-e2e/requests/{RIDS[0]}/req")["created"] == fake.now_ms
    assert relay.inbox.queues["chat"].get_nowait() == RIDS[0]
    assert RIDS[0] in relay.server.local  # its claim needs no Firebase
    queued = relay.inbox.tree[RIDS[0]]["req"]
    assert isinstance(queued["created"], int)
    assert queued["kind"] == "stop"


def test_accept_keeps_an_echo_that_came_first(tmp_path: Path) -> None:
    relay = _relay(tmp_path, FakeRtdb())
    echoed = request("stop", STOP, created=7)
    relay.inbox.tree[RIDS[1]] = {"req": echoed}
    relay.inbox.queued.add(RIDS[1])

    async def go() -> tuple[int, dict[str, Any]]:
        try:
            return await local_send.accept(relay, RIDS[1], request("stop", STOP))
        finally:
            await relay.w.rtdb.aclose()

    assert asyncio.run(go())[0] == 202
    assert relay.inbox.tree[RIDS[1]]["req"] is echoed
    assert relay.inbox.queues["chat"].empty()  # queued once, by the echo


def test_accept_refuses_bad_input_and_reports_a_failed_write(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    relay = _relay(tmp_path, FakeRtdb())

    async def fail(*_args: object) -> None:
        why = "offline"
        raise RtdbError(why)

    async def go() -> list[int]:
        stop = request("stop", STOP)
        try:
            codes = [
                (await local_send.accept(relay, "not-a-ulid", stop))[0],
                (await local_send.accept(relay, RIDS[2], "junk"))[0],
            ]
            monkeypatch.setattr(relay.w.rtdb, "put", fail)
            codes.append((await local_send.accept(relay, RIDS[2], stop))[0])
            return codes
        finally:
            await relay.w.rtdb.aclose()

    assert asyncio.run(go()) == [400, 400, 502]
    assert relay.inbox.tree == {}


def test_route_answers_over_http(tmp_path: Path) -> None:
    relay = _relay(tmp_path, FakeRtdb())
    app = Starlette(routes=[local_send.route(relay)])
    with TestClient(app) as client:
        bad = client.post(f"/api/relay/{RIDS[3]}", content=b"{not json")
        ok = client.post(f"/api/relay/{RIDS[3]}", json=request("stop", STOP))
    assert bad.status_code == 400
    assert ok.status_code == 202
    assert ok.json() == {"rid": RIDS[3]}
    assert RIDS[3] in relay.inbox.queued
