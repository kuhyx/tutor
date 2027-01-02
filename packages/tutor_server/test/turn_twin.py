"""What the Python code makes of made-up replies, and its command lines."""

import dataclasses
import json
import logging
import os
import sys

from claude_agent_sdk._internal.transport.subprocess_cli import (
    SubprocessCLITransport,
)

from tutor import backend_mode, choices
from tutor.models import TURN_SCHEMA, TurnError, TutorTurn
from tutor.research import ResearchBudget, research_options
from tutor.session import isolated_options
from tutor.trace import traced


def read(raw):
    try:
        turn = TutorTurn.from_json(raw)
    except TurnError as err:
        logging.warning("refused: %s", err)
        return f"refused: {err}"
    fields = dataclasses.asdict(turn)
    fields["boxes"] = choices.boxes(
        list(turn.questions), [sorted(c) for c in turn.choices], "Why?"
    )
    fields["choices"] = [sorted(c) for c in turn.choices]
    return fields


def started(options):
    options = dataclasses.replace(options, cli_path="/bin/claude")
    line = SubprocessCLITransport(prompt="", options=options)._build_command()[1:]
    line = [
        ["schema", json.loads(a.partition("=")[2])] if "--json-schema" in a else a
        for a in line
    ]
    return [line, options.env, str(options.cwd)]


job = json.load(sys.stdin)
os.environ["TUTOR_DATA"] = job["data"]
os.environ["TUTOR_MODEL_CLI"] = "/bin/claude"
clock = [0.0]
budget = ResearchBudget(seconds=90, now=lambda: clock[0])
free = []
token = backend_mode.FREE.set(True)
free.append(started(research_options("free")))
backend_mode.FREE.reset(token)
said = {
    "schema": TURN_SCHEMA,
    "turns": [read(raw) for raw in job["turns"]],
    "options": [
        started(isolated_options("-zażółć")),
        started(isolated_options("text", structured=False)),
        started(traced(research_options("research"))),
        started(research_options("plain", structured=False)),
        *free,
    ],
}


def hook(at, data):
    clock[0] = at
    step = budget.pre_tool_use(data, None, None)
    try:
        step.send(None)
    except StopIteration as done:
        logging.warning("the hook said: %s", done.value)
        return done.value


said["hooks"] = [hook(at, data) for at, data in job["tools"]]
clock[0] = 0.0
budget.start()
said["hooks"] += [hook(at, data) for at, data in job["tools"]]
json.dump(said, sys.stdout)
