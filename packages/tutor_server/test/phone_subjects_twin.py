"""What Python makes of the sets of changes of ``phone_subjects_twin_test.dart``."""

import json
import os
from pathlib import Path
import sys

from tutor import feedback, phone_subjects
from tutor.curriculum.subject_store import SubjectStore


def change(path, edits):
    """Set what the PC changed: a list of keys down to each value."""
    data = json.loads(path.read_text())
    for keys, value in edits:
        node = data
        for key in keys[:-1]:
            node = node[key]
        if value is None:
            node.pop(keys[-1], None)
        else:
            node[keys[-1]] = value
    path.write_text(json.dumps(data))


def play(case):
    """The answers to the sets, and the reports at the end."""
    root = Path(case["root"])
    os.environ["TUTOR_DATA"] = str(root)
    store = SubjectStore(root)
    said = []
    for step in case["steps"]:
        if "file" in step:
            change(root / step["file"], step["edits"])
            continue
        keys = ("subject", "device", "id", "sent", "at")
        said.append(phone_subjects.take(store, *(step[key] for key in keys)))
    return [said, feedback.load()]


json.dump([play(case) for case in json.load(sys.stdin)], sys.stdout)
