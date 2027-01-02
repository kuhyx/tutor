"""What the handlers of Python answer to the requests of ``handler_rig.dart``."""

import asyncio
import importlib
import json
import logging
import os
import sys
import time
from types import SimpleNamespace

from crdt_sync import Argon2Params
from random_lesson import JOB, NOW, begin

from tutor import outage
from tutor.curriculum.errors import RequestError as CurriculumError
from tutor.relay import e2e
from tutor.relay.chat import CHAT_HANDLERS
from tutor.relay.context import RequestContext
from tutor.relay.errors import RequestError
from tutor.relay.protocol import validate
from tutor.relay.rtdb import Rtdb

os.environ.update(JOB["env"])
time.time_ns = lambda: round(NOW[0] * 1000) * 1_000_000
FAKES = importlib.import_module(JOB["fakes"]) if JOB["fakes"] else None


async def token():
    """What the database of the test takes."""
    return "secret-token"


async def answer(context):
    """The result of one request, or what refused it."""
    try:
        return await CHAT_HANDLERS[context.request.kind](context)
    except (RequestError, CurriculumError) as exc:
        logging.warning("refused: %s", exc)
        return ["refused", exc.code, str(exc), exc.extra]
    except outage.ClaudeUnavailableError as exc:
        logging.warning("outage: %s", exc)
        return ["outage", exc.reason]


async def play(case):
    """The answer to each step."""
    engine = begin({"root": case["root"], "replies": [], "free": False}).engine
    if FAKES:
        FAKES.begin(engine, case)
    bare = Rtdb(case["url"], token)
    key = await e2e.unlock(bare, "open", Argon2Params(64, 1, 1))
    rtdb = Rtdb(case["url"], token, sealer=e2e.Sealer(key.cipher()))
    said = []
    for step in case["steps"]:
        NOW[0] = step["now"]
        for path, value in step.get("writes", []):
            await rtdb.put(path, value)
        try:
            request = validate(step["rid"], step["request"])
        except RequestError as exc:
            logging.warning("bad request: %s", exc)
            said.append(["refused", exc.code, str(exc), {}])
            continue
        context = RequestContext(
            request=request,
            engine=engine,
            rtdb=rtdb,
            publisher=SimpleNamespace(),
            phase=lambda _: None,
            now=lambda: NOW[0],
        )
        said.append(await answer(context))
    said.append([await rtdb.get(path) for path in case["left"]])
    await rtdb.aclose()
    return said


json.dump([asyncio.run(play(case)) for case in JOB["lessons"]], sys.stdout)
