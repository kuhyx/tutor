"""What the chat handlers of Python give for ``chat_twin_test.dart``."""

import asyncio
import json
import logging
import sys
from types import SimpleNamespace

from random_lesson import JOB, NOW, Lesson, begin

from tutor import local_model, outage
from tutor.relay.chat import CHAT_HANDLERS
from tutor.relay.context import RequestContext
from tutor.relay.protocol import validate

local_model.ready = lambda: False
by_engine = Lesson.run


async def run(self, step):
    """The answer to the request of ``step``, and the lesson after it."""
    if "request" not in step:
        return await by_engine(self, step)

    async def pick(_path):
        return step["pick"]

    request = validate(step["rid"], step["request"])
    context = RequestContext(
        request=request,
        engine=self.engine,
        rtdb=SimpleNamespace(get=pick),
        publisher=None,
        phase=lambda _: None,
        now=lambda: NOW[0],
    )
    try:
        result = await CHAT_HANDLERS[request.kind](context)
    except outage.ClaudeUnavailableError as exc:
        logging.warning("outage: %s", exc)
        return ["outage", exc.reason]
    return [result, self.engine.state()]


Lesson.run = run


async def lesson(case):
    """What each step gives."""
    one = begin(case)
    return [await one.said(step) for step in case["steps"]]


json.dump([asyncio.run(lesson(case)) for case in JOB["lessons"]], sys.stdout)
