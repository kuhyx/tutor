# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Local first: the local copy, writes kept while Firebase is out, the page's listens."""

from __future__ import annotations

import asyncio
from types import SimpleNamespace
from typing import TYPE_CHECKING, Any, cast

import pytest
from starlette.requests import Request
from starlette.responses import StreamingResponse

from tutor.relay import local_stream
from tutor.relay.claims import Claim
from tutor.relay.local_first import LocalFirst, Mirror, transient
from tutor.relay.rtdb import SERVER_TIME, RtdbError
from tutor.tests._fake_rtdb import FakeRtdb
from tutor.tests._relay_support import RIDS

if TYPE_CHECKING:
    from collections.abc import AsyncGenerator

SID = "20261213-114150-5d95"
NOW = 1_800_000_000.0


def _drain(sub: Any) -> list[tuple[str, dict[str, Any]]]:
    return [sub.queue.get_nowait() for _ in range(sub.queue.qsize())]


def test_mirror_tells_each_listener_what_changed_below_or_above_it() -> None:
    m = Mirror()
    session = m.subscribe(("sessions", SID))
    live = m.subscribe(("live",))
    asks = m.subscribe(("requests",), start_at=RIDS[1])
    assert _drain(session) == [("put", {"path": "/", "data": None})]
    _drain(live)
    _drain(asks)
    m.put(("sessions", SID, "msgs"), {"m0001": {"text": "hi"}})
    m.patch(("sessions", SID, "meta"), {"busy": {"phase": "thinking"}})
    m.patch(("sessions", SID, "meta"), {"busy": None})
    m.put(("requests", RIDS[0], "result"), {"ok": True})  # before the range
    m.put(("requests", RIDS[2], "result"), {"ok": True})
    assert _drain(session) == [
        ("put", {"path": "/msgs", "data": {"m0001": {"text": "hi"}}}),
        ("patch", {"path": "/meta", "data": {"busy": {"phase": "thinking"}}}),
        ("patch", {"path": "/meta", "data": {"busy": None}}),
    ]
    assert _drain(live) == []
    assert _drain(asks) == [
        ("put", {"path": f"/{RIDS[2]}/result", "data": {"ok": True}})
    ]
    m.put(("requests",), {RIDS[0]: {"x": 1}, RIDS[3]: {"x": 2}})  # a write above
    assert _drain(asks) == [("put", {"path": "/", "data": {RIDS[3]: {"x": 2}}})]
    assert m.get(("sessions", SID, "meta")) is None  # RTDB keeps no empty node
    m.fill(
        ("sessions", SID), {"msgs": {"m0001": {"text": "old"}}, "receipts": {"r": 1}}
    )
    assert m.get(("sessions", SID)) == {
        "msgs": {"m0001": {"text": "hi"}},  # written beats seeded
        "receipts": {"r": 1},
    }
    assert m.knows(("sessions", SID, "msgs", "m0001"))
    assert not m.knows(("live",))
    _drain(session)
    m.unsubscribe(session)
    m.unsubscribe(session)
    m.put(("sessions", SID), None)
    assert _drain(session) == []


def test_which_errors_pass_by_themselves() -> None:
    assert transient(RtdbError("PUT live: ConnectError"))
    assert transient(RtdbError("firebase auth failed: network error"))
    assert transient(RtdbError("PUT live: HTTP 503"))
    assert transient(RtdbError("PUT live: HTTP 429"))
    assert not transient(RtdbError("PUT live: HTTP 400"))


def _offline(db: LocalFirst) -> bool:
    return db.offline


def _db(fake: FakeRtdb) -> LocalFirst:
    db = fake.rtdb().like(LocalFirst)
    db.now = lambda: NOW
    return db


def test_writes_are_kept_while_firebase_is_out_and_sent_once_back(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    fake = FakeRtdb()
    db = _db(fake)
    monkeypatch.setattr("tutor.relay.local_first.RETRY_S", (0.01,))
    meta = f"/sessions/{SID}/meta"

    async def go() -> None:
        await db.put("live", {"session": SID})  # online: Firebase at once
        assert fake.get("tutor/v1-e2e/live") == {"session": SID}
        fake.raise_on.update(
            {
                ("PATCH", meta),  # the outage, as each kept write meets it
                ("PUT", f"{meta}/busy"),
                ("DELETE", "/live"),
                ("PUT", f"/requests/{RIDS[0]}"),
            }
        )
        await db.patch(f"sessions/{SID}/meta", {"busy": {"phase": "thinking"}})
        assert db.offline
        # Offline: no call goes out; each lands in the copy at once.
        stored = await db.put(
            f"requests/{RIDS[0]}/result", {"ok": True, "at": SERVER_TIME}
        )
        await db.delete("live")
        await db.put(f"requests/{RIDS[0]}", {"result": {"ok": True, "at": 5}})
        assert stored == {"ok": True, "at": int(NOW * 1000)}
        assert list(db.dirty) == [
            ("sessions", SID, "meta", "busy"),
            ("live",),
            ("requests", RIDS[0]),  # covers the result written before it
        ]
        assert ("PUT", f"/requests/{RIDS[0]}/result") not in fake.log
        await asyncio.sleep(0.05)  # Firebase still out: the task keeps trying
        assert db.offline
        fake.raise_on.clear()
        for _ in range(100):
            if not _offline(db):
                break
            await asyncio.sleep(0.01)
        assert not _offline(db)
        assert db.dirty == {}
        await db.aclose()

    asyncio.run(go())
    assert fake.get(f"tutor/v1-e2e/sessions/{SID}/meta/busy") == {"phase": "thinking"}
    assert fake.get("tutor/v1-e2e/live") is None
    assert fake.get(f"tutor/v1-e2e/requests/{RIDS[0]}/result") == {"ok": True, "at": 5}


def test_a_refused_write_still_raises_and_conditional_writes_stay_remote() -> None:
    fake = FakeRtdb()
    db = _db(fake)
    fake.fail[("PUT", "/live")] = 400

    async def go() -> None:
        with pytest.raises(RtdbError):
            await db.put("live", {"session": SID})
        assert not db.offline
        claim = Claim(db, RIDS[1], "w", lambda: NOW)
        assert await claim.take()  # ETag race, as before
        assert db.mirror.get(("requests", RIDS[1], "claim", "by")) == "w"
        await db.delete(f"requests/{RIDS[1]}", if_match="nope")
        await db.aclose()

    with pytest.raises(RtdbError):
        asyncio.run(go())
    assert db.at("x").root == "x"


def test_a_local_claim_needs_no_firebase() -> None:
    fake = FakeRtdb()
    db = _db(fake)
    fake.raise_on.update({("GET", f"/requests/{RIDS[2]}/claim")})
    fake.raise_on.update({("PUT", f"/requests/{RIDS[2]}/claim")})

    async def go() -> None:
        claim = Claim(db, RIDS[2], "w", lambda: NOW, local=True)
        assert await claim.take()
        claim.busy_session = SID
        claim.set_phase("thinking")
        await claim._write(phase_changed=True)
        db.dirty.clear()  # nothing to send at close
        await db.aclose()

    asyncio.run(go())
    assert db.mirror.get(("requests", RIDS[2], "claim", "phase")) == "thinking"
    assert db.mirror.get(("sessions", SID, "meta", "busy", "phase")) == "thinking"


def test_mirror_urls_and_ranges() -> None:
    root = "tutor/v1-e2e"
    assert local_stream.parts_of(f"{root}/live.json") == ("live",)
    assert local_stream.parts_of(f"{root}/sessions/{SID}.json") == ("sessions", SID)
    assert local_stream.parts_of(f"{root}/sessions/x.json") is None
    assert local_stream.parts_of(f"{root}/subjects.json") is None
    assert local_stream.parts_of("other/live.json") is None
    assert local_stream.start_at({"startAt": f'"{RIDS[0]}"'}) == RIDS[0]
    assert local_stream.start_at({"startAt": "{bad"}) is None
    assert local_stream.start_at({"startAt": "5"}) is None
    assert local_stream.start_at({}) is None


def _relay(db: LocalFirst, doc: object) -> Any:
    async def view(_sid: str) -> object:
        return doc

    publisher = SimpleNamespace(view=view, live_node=lambda: {"session": SID})
    presence = SimpleNamespace(node=lambda: {"dev": "pc"})
    return SimpleNamespace(
        w=SimpleNamespace(publisher=publisher, worker="w"), presence=presence
    )


async def _frames(db: LocalFirst, relay: Any, path: str, count: int) -> list[str]:
    route = local_stream.route(relay, db)
    query = f'orderBy="$key"&startAt="{RIDS[1]}"'.encode()
    scope = {
        "type": "http",
        "method": "GET",
        "path": f"/api/mirror/{path}",
        "path_params": {"path": path},
        "query_string": query,
        "headers": [],
    }
    response = await route.endpoint(Request(scope))
    assert isinstance(response, StreamingResponse)
    body = cast("AsyncGenerator[str]", response.body_iterator)
    out = [await anext(body) for _ in range(count)]
    await body.aclose()
    return out


def test_the_page_listens_to_the_local_copy(monkeypatch: pytest.MonkeyPatch) -> None:
    db = _db(FakeRtdb())
    doc = SimpleNamespace(
        meta={"stopped": False}, msgs={"m0001": {"t": 1}}, receipts={}
    )
    relay = _relay(db, doc)
    monkeypatch.setattr(local_stream, "KEEP_ALIVE_S", 0.01)

    async def go() -> list[list[str]]:
        session = await _frames(db, relay, f"tutor/v1-e2e/sessions/{SID}.json", 2)
        live = await _frames(db, relay, "tutor/v1-e2e/live.json", 1)
        workers = await _frames(db, relay, "tutor/v1-e2e/presence/workers.json", 1)
        db.mirror.put(("requests", RIDS[0]), {"x": 0})
        db.mirror.put(("requests", RIDS[2]), {"x": 2})
        asks = await _frames(db, relay, "tutor/v1-e2e/requests.json", 1)
        missing = await route_404(db, relay)
        await db.aclose()
        return [session, live, workers, asks, [missing]]

    session, live, workers, asks, missing = asyncio.run(go())
    assert session[0].startswith("event: put\ndata: ")
    assert '"m0001": {"t": 1}' in session[0]
    assert session[1] == "event: keep-alive\ndata: null\n\n"
    assert f'"session": "{SID}"' in live[0]
    assert '"w": {"dev": "pc", "beat": 1800000000000}' in workers[0]
    assert RIDS[2] in asks[0]
    assert RIDS[0] not in asks[0]
    assert missing == ["404"]
    assert not db.mirror.subs  # every closed listen let go


async def route_404(db: LocalFirst, relay: Any) -> str:
    route = local_stream.route(relay, db)
    scope = {
        "type": "http",
        "method": "GET",
        "path": "/api/mirror/x",
        "path_params": {"path": "tutor/v1-e2e/subjects.json"},
        "query_string": b"",
        "headers": [],
    }
    response = await route.endpoint(Request(scope))
    return str(response.status_code)


def test_reads_while_firebase_is_out_get_the_copy_or_the_last_value() -> None:
    fake = FakeRtdb()
    db = _db(fake)

    async def go() -> None:
        await db.put("prefs/current_subject", "lean")
        await db.put("live", {"session": SID})
        assert await db.get("prefs/current_subject") == "lean"
        db.mirror.known.clear()  # as if the app wrote it, not this worker
        fake.raise_on.update(
            {
                ("GET", "/prefs/current_subject"),
                ("GET", "/live"),
                ("GET", "/subjects"),
                ("GET", "/log"),
            }
        )
        assert await db.get("prefs/current_subject") == "lean"  # read before
        db.mirror.put(("live",), {"session": "s2"})
        assert await db.get("live") == {"session": "s2"}  # the copy
        with pytest.raises(RtdbError):
            await db.get("subjects")  # never read: nothing to give
        with pytest.raises(RtdbError):
            await db.get("log", {"shallow": "true"})
        await db.aclose()

    asyncio.run(go())
