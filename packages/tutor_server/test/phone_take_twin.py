"""What Python makes of the lines of phones from ``phone_take_twin_test.dart``."""

import json
import os
from pathlib import Path
import sys

from tutor import feedback, phone_take


def play(case):
    """What each step gives, and the reports at the end."""
    os.environ["TUTOR_DATA"] = case["root"]
    sessions = Path(case["root"]) / "sessions"
    said = []
    for step in case["steps"]:
        sid, dev, now = step["session"], step["device"], step["now"]
        lines = {int(n): line for n, line in step["lines"].items()}
        asked = []

        def pay(one, asked=asked, step=step):
            asked.append(one)
            return step["paid"]

        taken = phone_take.take(sessions, sid, dev, lines, now)
        phone_take.settle(sessions, sid, dev, now, pay)
        said.append([taken, phone_take.refused_count(sessions, sid, dev), asked])
    return [said, feedback.load()]


json.dump([play(case) for case in json.load(sys.stdin)], sys.stdout)
