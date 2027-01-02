"""What the Python module state and due times write for the steps of a test."""

import json
import os
from pathlib import Path
import sys

from tutor.curriculum import module_state, review_due
from tutor.curriculum.module_state import WatchedLog, WatchedStore
from tutor.curriculum.records import CardRec
from tutor.curriculum.subject_store import Change


def do(root, step):
    """One step at its own time, in ms."""
    kind, now, subject, data = step
    store = WatchedStore(root, lambda: now)
    if kind == "start":
        module_state.backfill(root, now / 1000)
        review_due.backfill(root, now / 1000, module_state.SUBJECTS)
    elif kind == "events":
        WatchedLog(root, lambda: now).append(data)
    elif kind == "cards":
        cards = {c: CardRec.from_json(raw) for c, raw in data.items()}
        store.commit(subject, store.need_meta(subject), Change(cards=cards))
    else:
        plan = store.plan(subject)
        store.commit(subject, store.need_meta(subject), Change(plan=plan))


job = json.load(sys.stdin)
os.environ["TUTOR_KEY"] = job["key"]
said = []
for folder in job["folders"]:
    here = Path(folder["root"])
    for one in folder["steps"]:
        do(here, one)
    said.append(
        {
            subject: [
                {m: [s.held(), s.why()] for m, s in found.items()},
                review_due.due_times(here, subject),
            ]
            for subject in sorted(module_state.SUBJECTS)
            if (found := module_state.statuses(here, subject)) is not None
        }
    )
json.dump(said, sys.stdout)
