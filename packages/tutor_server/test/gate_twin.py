"""What the Python lock reads from the ledger, for each case."""

from dataclasses import astuple
from datetime import date
import json
import logging
from pathlib import Path
import sys

from tutor.gate_state import read_progress
from tutor.ledger_io import Paths

logging.disable(logging.CRITICAL)

out = []
for case in json.load(sys.stdin):
    folder = Path(case["folder"])
    paths = Paths(data_dir=folder, key_file=folder / "key")
    progress = read_progress(paths, date.fromisoformat(case["day"]))
    out.append(None if progress is None else astuple(progress))
json.dump(out, sys.stdout)
