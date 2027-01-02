"""What the Python relay publishes of the lessons of its Dart twin."""

import asyncio
import json
import sys
from pathlib import Path

from random_lesson import JOB, NOW, begin

from tutor import diagrams, guard_route
from tutor.relay.done import DoneMap
from tutor.relay.projection import Publisher

GUARD = [None]
guard_route.fetch = lambda: GUARD[0]


class Recorder:
    """The database: it notes each write and keeps what was last put."""

    def __init__(self, nodes):
        """With ``nodes`` to read."""
        self.calls, self.nodes = [], nodes

    def _take(self, *call):
        self.calls.append(json.loads(json.dumps(call)))

    async def get(self, path):
        """What the job says."""
        return self.nodes.get(path)

    async def put(self, path, value):
        """Note it."""
        self._take("put", path, value)

    async def patch(self, path, value):
        """Note it."""
        self._take("patch", path, value)


async def lesson(case):
    """The writes after each step."""
    one = begin(case)
    done = DoneMap(Path(case["root"]) / "done.jsonl", 0.0)
    diagrams.CACHE = Path(case["drawings"])
    made = []
    publisher = None
    for step in case["steps"]:
        before = one.engine
        await one.said(step)
        GUARD[0] = step["guard"]
        db = Recorder(step["nodes"])
        if publisher is None or one.engine is not before:
            publisher = Publisher(
                db, one.engine, done, lambda page: page + "?w", lambda: NOW[0]
            )
        publisher._rtdb = db
        if step["op"] == "reply" and step["id"] != "same":
            done.add(step["id"], NOW[0], "phone", "turn", {})
        match step["publish"]:
            case "startup":
                db.calls.append(await publisher.startup())
            case "force":
                db.calls.append(await publisher.startup(force=True))
            case "after":
                await publisher.after({one.engine.session_id, "", "x"})
            case "stats":
                await publisher.stats()
            case _:
                await publisher.refresh()
        made.append(db.calls)
    return made


json.dump([asyncio.run(lesson(case)) for case in JOB["lessons"]], sys.stdout)
