"""What Python makes of the reports of ``feedback_twin_test.dart``."""

import asyncio
import json
import sys
from types import SimpleNamespace

from random_lesson import JOB, begin

from tutor import feedback
from tutor.relay import feedback_drain
from tutor.relay.rtdb import Rtdb


async def token():
    """What the database of the test takes."""
    return "secret-token"


async def play(case):
    """The reports and the database after each drain."""
    engine = begin({"root": case["root"], "replies": [], "free": False}).engine
    rtdb = Rtdb(case["url"], token)
    for path, value in case["writes"]:
        await rtdb.put(path, value)
    wiring = SimpleNamespace(rtdb=rtdb, engine=engine)
    moved = [await feedback_drain.drain(wiring) for _ in range(2)]
    solved = [feedback.resolve(1), feedback.resolve(999)]
    left = [await rtdb.get("feedback"), await rtdb.get("uploads")]
    await rtdb.aclose()
    return [moved, solved, left, feedback.load()]


json.dump([asyncio.run(play(case)) for case in JOB["lessons"]], sys.stdout)
