"""What the Python code reads out of the messages of made-up turns."""

import json
import sys

from claude_agent_sdk._internal.message_parser import parse_message

from tutor import outage, revive
from tutor.trace import Trace


job = json.load(sys.stdin)
said = []
for turn in job["turns"]:
    trace = Trace()
    messages = [parse_message(message) for message in turn]
    grown = []
    for message in messages:
        grown.append([trace.feed(message), trace.draft, trace.draft_epoch])
    down = outage.detect(messages)
    said.append(
        {
            "grown": grown,
            "steps": trace.steps(),
            "down": None if down is None else [str(down), down.fields()],
        }
    )
memory = revive.Memory()
led = []
for prompt, reply, lost in job["talk"]:
    memory.lost = memory.lost or lost
    led.append(memory.lead(prompt))
    if reply is not None:
        memory.answered(prompt, reply)
tail = revive.StderrTail(lambda _line: None)
for line in job["lines"]:
    tail(line)
json.dump({"turns": said, "led": led, "tail": [tail.take(), tail.take()]}, sys.stdout)
