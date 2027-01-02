"""Merges of subjects by the Python code: one data folder for each case."""

import json
import logging
import os
from pathlib import Path
import sys

JOB = json.load(sys.stdin)
os.environ.update(TUTOR_KEY=JOB["key"])

from tutor.curriculum import merge, merge_cli
from tutor.curriculum.context import Context
from tutor.curriculum.errors import RequestError

logging.disable(logging.CRITICAL)
TOOL = ".venv/bin/python -m tutor subject"


def none(*_args):
    """No model and no page is asked in a merge."""
    raise AssertionError


out = []
for case in JOB["cases"]:
    root = Path(case["root"])
    os.environ["TUTOR_DATA"] = str(root)
    ctx = Context(
        root,
        clock=lambda: JOB["at"],
        model=none,
        draft=none,
        outline=none,
        fetch=none,
        device="pc",
    )
    args = merge_cli._parser().parse_args(case["args"])
    try:
        lines = merge_cli._run(ctx, args)
    except RequestError as err:
        logging.warning("refused, as in Dart: %s", err)
        out.append([err.code, err.message])
        continue
    for note in root.glob("backups/*/UNDO.txt"):
        text = note.read_text("utf-8").replace(TOOL, "tutor subject")
        text = text.replace("Undo, from a tutor checkout. What", "Undo. What")
        text = text.replace(
            "reviewed or flagged\nin it), from a tutor checkout:",
            "reviewed or\nflagged in it):",
        )
        note.write_text(text, "utf-8")
    out.append([lines, merge.resolve(root, case["args"][0])])
json.dump(out, sys.stdout)
