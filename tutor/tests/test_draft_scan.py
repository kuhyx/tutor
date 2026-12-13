# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The reply's text while it streams: the scanner, the trace, the publisher."""

from __future__ import annotations

import asyncio
import json
from typing import TYPE_CHECKING, cast

from claude_agent_sdk import StreamEvent

from tutor.draft_scan import Scanner
from tutor.models import TURN_SCHEMA
from tutor.relay.live_trace import TracePublisher
from tutor.tests._fake_rtdb import FakeRtdb
from tutor.tests._relay_support import RIDS
from tutor.trace import Trace

if TYPE_CHECKING:
    from tutor.relay.rtdb import Rtdb

SID = "20200101-000000-abcd"
PROGRESS = f"tutor/v1-e2e/sessions/{SID}/progress"


def _scan(text: str, step: int = 3) -> list[str]:
    """Each draft seen while ``text`` streams in pieces of ``step``."""
    scan, seen = Scanner(), []
    for i in range(0, len(text), step):
        scan.feed(text[i : i + step])
        seen.append(scan.draft())
    return seen


def test_the_draft_shows_only_once_no_picture_is_known() -> None:
    message = 'Hi "you" \\ café \U0001f600\nline two'
    turn = {"images": [], "message": message, "questions": ["Why?"]}
    seen = _scan(json.dumps(turn))
    assert seen[-1] == message
    # Every draft is a start of the message, and none ever shrinks.
    assert all(message.startswith(d) for d in seen)
    assert [len(d) for d in seen] == sorted(len(d) for d in seen)
    for step in (1, 2, 5, 7):  # escapes cut at every place
        assert all(message.startswith(d) for d in _scan(json.dumps(turn), step))
    with_pictures = {"images": [{"terms": ["lever"]}], "message": message}
    assert set(_scan(json.dumps(with_pictures))) == {""}
    late = {"message": message, "images": []}  # order not kept: shown at the end
    assert _scan(json.dumps(late))[-1] == message
    assert _scan(json.dumps({"message": message}))[-1] == ""  # never known
    assert _scan('{"images": null, "message": "ok"}')[-1] == "ok"
    nested = {"check": {"message": "no", "images": []}, "message": "yes"}
    assert _scan(json.dumps(nested))[-1] == ""  # only top-level keys count


def test_pictures_state() -> None:
    scan = Scanner()
    scan.feed('{"images": ')
    assert scan.pictures() == "unknown"
    scan.feed("[ ")
    assert scan.pictures() == "unknown"
    scan.feed("]")
    assert scan.pictures() == "none"
    scan = Scanner()
    scan.feed('{"images": "x"')
    assert scan.pictures() == "unknown"


def test_the_schema_asks_images_before_the_message() -> None:
    keys = list(cast("dict[str, object]", TURN_SCHEMA["properties"]))
    assert keys.index("images") < keys.index("message")


def _start(index: int, name: str = "StructuredOutput") -> StreamEvent:
    block = {"type": "tool_use", "name": name, "id": "t", "input": {}}
    event = {"type": "content_block_start", "index": index, "content_block": block}
    return StreamEvent(uuid="u", session_id="s", event=event)


def _json(index: int, piece: str) -> StreamEvent:
    delta = {"type": "input_json_delta", "partial_json": piece}
    event = {"type": "content_block_delta", "index": index, "delta": delta}
    return StreamEvent(uuid="u", session_id="s", event=event)


def test_the_trace_follows_the_output_call_only() -> None:
    t = Trace()
    assert not t.feed(_start(0, "WebSearch"))
    assert not t.feed(_json(0, '{"images": [], "message": "no"'))
    assert t.draft == ""
    assert not t.feed(_start(1))
    assert not t.feed(_json(1, '{"images": [], "mess'))
    assert t.feed(_json(1, 'age": "Hel'))
    assert not t.feed(_json(0, "ignored"))
    assert t.feed(_json(1, 'lo"'))
    assert t.draft == "Hello"
    assert not t.feed(_json(1, ', "questions": []}'))
    assert t.steps() == []  # the text is no step
    assert t.feed(_start(2))  # asked again: the text starts over
    assert (t.draft, t.draft_epoch) == ("", 2)


def test_the_publisher_appends_the_draft_and_starts_over_on_a_new_epoch() -> None:
    fake = FakeRtdb()

    async def no_wait(_s: float) -> None:
        await asyncio.sleep(0)

    async def settle() -> None:
        for _ in range(20):
            await asyncio.sleep(0)

    async def go() -> None:
        pub = TracePublisher(fake.rtdb(), SID, RIDS[0], every=0, sleep=no_wait)
        runner = asyncio.create_task(pub.run())
        t = Trace()
        t.feed(_start(1))
        for piece in ['{"images": [], "message": "Hel', "lo", ' you"}']:
            t.feed(_json(1, piece))
            pub.update(t)
            await settle()
        assert fake.get(PROGRESS) == {
            "rid": RIDS[0],
            "draft": {"e1": {"c0001": "Hel", "c0002": "lo", "c0003": " you"}},
        }
        t.feed(_start(2))
        t.feed(_json(2, '{"images": [], "message": "Again'))
        pub.update(t)
        await settle()
        assert fake.get(f"{PROGRESS}/draft/e2") == {"c0001": "Again"}
        runner.cancel()
        assert await pub.clear()

    asyncio.run(go())
    assert fake.get(PROGRESS) is None


def test_text_that_grows_during_a_write_goes_in_the_next_piece() -> None:
    t = Trace()
    t.feed(_start(1))
    t.feed(_json(1, '{"images": [], "message": "Hel'))
    writes: list[tuple[str, object]] = []

    class Grows:
        """Records each write; the model adds text while the first one runs."""

        async def put(self, at: str, value: object) -> None:
            writes.append((at, value))
            t.feed(_json(1, "lo"))

        async def patch(self, at: str, value: object) -> None:
            writes.append((at, value))

    async def go() -> None:
        pub = TracePublisher(cast("Rtdb", Grows()), SID, RIDS[0], every=0)
        pub.update(t)
        await pub._flush()
        await pub._flush()

    asyncio.run(go())
    assert [value for _, value in writes] == [
        {"rid": RIDS[0], "draft": {"e1": {"c0001": "Hel"}}},
        {"c0002": "lo"},
    ]
