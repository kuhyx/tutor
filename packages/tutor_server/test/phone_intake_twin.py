"""What Python makes of a phone's nodes of ``phone_intake_twin_test.dart``."""

import asyncio
import json
import sys
from types import SimpleNamespace

from crdt_sync import Argon2Params
from random_lesson import JOB, NOW, begin

from tutor import feedback
from tutor.relay import e2e
from tutor.relay.phone_intake import PhoneIntake
from tutor.relay.rtdb import Rtdb


async def token():
    """What the database of the test takes."""
    return "secret-token"


async def play(case):
    """What the phone is told after each round, and the reports."""
    engine = begin({"root": case["root"], "replies": [], "free": False}).engine
    bare = Rtdb(case["url"], token)
    key = await e2e.unlock(bare, "open", Argon2Params(64, 1, 1))
    rtdb = Rtdb(case["url"], token, sealer=e2e.Sealer(key.cipher()))
    wiring = SimpleNamespace(rtdb=rtdb, engine=engine, now=lambda: NOW[0])
    intake = PhoneIntake(wiring)
    said = []
    for step in case["steps"]:
        NOW[0] = step["now"]
        for path, value in step["writes"]:
            await rtdb.put(path, value)
        for path, value in step["bare"]:
            await bare.at(e2e.ROOT).put(path, value)
        if step["resume"]:
            await intake.before_resume(step["resume"])
        else:
            await intake.sync()
        said.append(await rtdb.get("phone"))
    await rtdb.aclose()
    return [said, feedback.load()]


json.dump([asyncio.run(play(case)) for case in JOB["lessons"]], sys.stdout)
