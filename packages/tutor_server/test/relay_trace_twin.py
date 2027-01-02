"""The Python relay's live trace for ``relay_trace_twin_test.dart``."""

import asyncio
import json
import logging
import sys
from types import SimpleNamespace

from tutor.relay import live_trace
from tutor.relay.rtdb import RtdbError

logging.disable(logging.CRITICAL)


class Recorder:
    """The database: it notes each write and fails as often as it is told."""

    def __init__(self):
        """Nothing written yet."""
        self.calls, self.failing = [], 0

    def _take(self, *call):
        self.calls.append(json.loads(json.dumps(call)))
        if self.failing:
            self.failing -= 1
            msg = "away"
            raise RtdbError(msg)

    async def put(self, path, value):
        """Note it."""
        self._take("put", path, value)

    async def patch(self, path, value):
        """Note it."""
        self._take("patch", path, value)

    async def delete(self, path):
        """Note it."""
        self._take("delete", path)


async def play(steps):
    """The writes that ``steps`` lead to, and what ``clear`` said."""
    db, traces = Recorder(), {}
    publisher = live_trace.TracePublisher(
        db, "s1", "r1", 0.5, lambda _: asyncio.sleep(0)
    )
    task = asyncio.create_task(publisher.run())
    cleared = []
    for step in steps:
        db.failing = step.get("failing", 0)
        if step.get("clear"):
            cleared.append(await publisher.clear())
            continue
        trace = traces.setdefault(
            step["trace"], SimpleNamespace(chunks=[], draft="", draft_epoch=0)
        )
        trace.chunks.extend(step.get("chunks", []))
        trace.draft = step.get("draft", trace.draft)
        trace.draft_epoch = step.get("epoch", trace.draft_epoch)
        publisher.update(trace)
        for _ in range(20):
            await asyncio.sleep(0)
    task.cancel()
    return {"calls": db.calls, "cleared": cleared}


job = json.load(sys.stdin)
json.dump(
    {
        "every": [live_trace.every_for(body) for body in job["bodies"]],
        "plays": [asyncio.run(play(steps)) for steps in job["plays"]],
    },
    sys.stdout,
)
