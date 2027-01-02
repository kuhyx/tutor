"""What the Python rules, profiles and learning log say to one job."""

import json
import logging
import os
from pathlib import Path
import sys
import tempfile

job = json.load(sys.stdin)
folder = Path(tempfile.mkdtemp())
os.environ["TUTOR_GUARD_CURRICULUM"] = str(folder / "curriculum.json")
os.environ["TUTOR_GUARD_POOL"] = str(folder / "pool.json")

from tutor import deck_rules, follow_up_rules, prompt_rules, struggle_rules
from tutor.curriculum import errors, eventlog, profiles, unit_problems


def profile(case):
    made = profiles.generated(case["subject"], case["draft"])
    stored = {**made.to_json(), **case["over"]}
    try:
        again = profiles.Profile.from_json(stored)
    except ValueError as err:
        logging.warning("refused: %s", err)
        return [made.to_json(), str(err)]
    full = again.with_topics(stored, case["titles"])
    return [made.to_json(), prompt_rules.render_system(full, case["struggle"])]


def log(case):
    root = Path(tempfile.mkdtemp())
    kept = eventlog.EventLog(root)
    fresh = [kept.mirror(dev, events) for dev, events in case]
    text = kept.path.read_text() if kept.path.is_file() else ""
    return [fresh, text, sorted(eventlog.archived_subjects(kept.read()))]


def problems(case):
    (folder / "curriculum.json").write_text(json.dumps(case["curriculum"]))
    (folder / "pool.json").write_text(json.dumps(case["pool"]))
    return [unit_problems.problems(s, m) for s, m in case["asked"]]


json.dump(
    {
        "here": eventlog.__file__,
        "rules": [
            follow_up_rules.FOLLOW_UP,
            struggle_rules.STRUGGLE_RULE,
            deck_rules.DECK_RULE,
        ],
        "errors": [
            errors.RequestError(code, "why", extra=extra).result(7)
            for code, extra in job["errors"]
        ],
        "profiles": [profile(case) for case in job["profiles"]],
        "logs": [log(case) for case in job["logs"]],
        "problems": [problems(case) for case in job["problems"]],
    },
    sys.stdout,
)
