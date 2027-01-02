"""What the Python Lean check says on the cards of a job, with a fake Lean."""

import json
import logging
import os
from pathlib import Path
import sys

JOB = json.load(sys.stdin)
os.environ["STARTS"] = JOB["starts"]

from tutor.curriculum import lean_check, lean_repl
from tutor.curriculum.errors import RequestError

logging.disable(logging.CRITICAL)
lean_check._lake = lambda: JOB["lake"]
lean_check.PROJECT = Path(JOB["project"])
lean_check.CARD_TIMEOUT_S = 2
out = []
for binary in JOB["binaries"]:
    lean_repl.REPL = Path(binary)
    for codes in JOB["cards"]:
        try:
            out.append(lean_check.check(codes))
        except RequestError as err:
            logging.warning("the check failed, as the Dart one must: %s", err)
            out.append([err.code, err.message])
    lean_repl.stop()
json.dump(out, sys.stdout)
