"""What the Python drill asks, grades and pays in ``drill_twin_test.dart``."""

import json
import logging
import os
from pathlib import Path
import sys

from tutor import distractors, drill, drill_fit, store
from tutor.cards import Card, Topic
from tutor.curriculum.context import Context

logging.disable(logging.CRITICAL)
JOB = json.load(sys.stdin)
os.environ["TUTOR_KEY"] = JOB["key"]


def options(case):
    """The options of one question, and the height of its page."""
    topics = {t: Topic(t, t, (t,)) for t in "ab"}
    pool = [
        Card(c["id"], c["front"], c["back"], "s", "e", topics[c["topic"]])
        for c in case["cards"]
    ]
    shown, answer = distractors.options_for(pool[0], pool, case["seed"])
    height = drill_fit.question_height(pool[0].front, pool[0].back, shown)
    return [shown, answer, distractors.fits(pool[0], shown), height]


def steps(case):
    """What each step of one drill gives."""
    root = Path(case["root"])
    os.environ["TUTOR_DATA"] = str(root)
    ctx = Context(root, device="pc", clock=lambda: 1700000000000)
    run, out = drill.Drill(store.Store(root), ctx), []
    for step in case["steps"]:
        if "next" in step:
            drill.ulid = lambda _, step=step: step["id"]
            out.append(run.next(step["next"], step["at"]))
            continue
        try:
            out.append(run.answer(step["id"], step["choice"], step["at"]))
        except drill.PromptGoneError as err:
            logging.warning("gone: %s", err)
            out.append(["gone", str(err)])
        except ValueError as err:
            logging.warning("bad: %s", err)
            out.append(["bad", str(err)])
    return out


json.dump(
    {
        "options": [options(case) for case in JOB["options"]],
        "drills": [steps(case) for case in JOB["drills"]],
    },
    sys.stdout,
)
