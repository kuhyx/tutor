"""What the Python read mode shows, writes and pays in ``read_twin_test.dart``."""

import json
import logging
import os
from pathlib import Path
import sys

from tutor import drill, read_mode, store
from tutor.curriculum.context import Context

logging.disable(logging.CRITICAL)
JOB = json.load(sys.stdin)
os.environ["TUTOR_KEY"] = JOB["key"]


def steps(case):
    """What each step of one data folder gives."""
    root, now = Path(case["root"]), [0]
    os.environ["TUTOR_DATA"] = str(root)
    ctx = Context(root, device="pc", clock=lambda: now[0])
    run, out = read_mode.ReadMode(store.Store(root), ctx), []
    for step in case["steps"]:
        now[0] = int(step["at"] * 1000)
        if "next" in step:
            read_mode.ulid = lambda _, step=step: step["id"]
            out.append(run.next(step["next"], step["at"]))
            continue
        try:
            out.append(run.rate(step["id"], step["rating"], step["at"]))
        except drill.PromptGoneError as err:
            logging.warning("gone: %s", err)
            out.append(["gone", str(err)])
        except ValueError as err:
            logging.warning("bad: %s", err)
            out.append(["bad", str(err)])
    return out


json.dump([steps(case) for case in JOB["cases"]], sys.stdout)
