"""Subjects cut anew by the Python code: one data folder for each case."""

import argparse
import json
import logging
from pathlib import Path
import sys

from tutor import sources
from tutor.curriculum import reshape_cli
from tutor.curriculum.context import Context
from tutor.curriculum.errors import RequestError

logging.disable(logging.CRITICAL)
JOB = json.load(sys.stdin)


def download(url):
    """The one page there is."""
    if url != JOB["page"]:
        raise OSError("gone")
    return JOB["text"].encode(), "text/plain"


def none(*_args):
    """No model is asked."""
    raise AssertionError


def make(root):
    """The subjects in ``root``."""
    return Context(
        Path(root),
        clock=lambda: JOB["at"],
        model=none,
        draft=none,
        outline=none,
        fetch=lambda _url: b"{}",
        device="pc",
    )


sources._download = download
out = []
for case in JOB["cases"]:
    args = argparse.Namespace(
        subject=case["subject"],
        plan=Path(case["plan"]),
        cards_from=case["copy"] and Path(case["copy"]),
        dry_run=case["dry"],
    )
    try:
        out.append(reshape_cli._run(make(case["root"]), args, make))
    except RequestError as err:
        logging.warning("refused, as in Dart: %s", err)
        out.append([err.code, err.message])
json.dump(out, sys.stdout)
