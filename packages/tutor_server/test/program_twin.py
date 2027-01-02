"""What `python -m tutor` answers to each command line, and its exit code."""

import contextlib
import io
import json
import logging
import os
import sys

from tutor.__main__ import main

logging.disable(logging.CRITICAL)


def code_of(args):
    """The exit code; argparse ends the program for a wrong use."""
    try:
        return main(args)
    except SystemExit as err:
        logging.warning("ended, as Dart does: %s", err)
        return err.code


out = []
for case in json.load(sys.stdin):
    os.environ.update(case["environment"])
    text = io.StringIO()
    with contextlib.redirect_stdout(text), contextlib.redirect_stderr(io.StringIO()):
        code = code_of(case["args"])
    # How to use a command is said in other words.
    out.append([code, "" if text.getvalue().startswith("usage:") else text.getvalue()])
json.dump(out, sys.stdout)
