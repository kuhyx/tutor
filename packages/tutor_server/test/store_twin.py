"""What the Python store and ledger do with each case of ``store_twin_test.dart``."""

import fcntl
import json
import logging
from pathlib import Path
import sys

from tutor import ledger_io, store

logging.disable(logging.CRITICAL)
job = json.load(sys.stdin)
folder = Path(job["folder"])
store._now = lambda: "2026-12-30T10:11:12+00:00"


def run(at, case):
    kept = store.Store(folder / "python" / str(at))
    if case["before"] is not None:
        kept.root.mkdir(parents=True)
        kept.progress_path.write_text(case["before"], encoding="utf-8")
    said = [getattr(kept, name)(*args) for name, *args in case["steps"]]
    files = sorted(p for p in kept.root.rglob("*") if p.is_file())
    return [said, [[str(p.relative_to(kept.root)), p.read_text()] for p in files]]


def ledger(text):
    file = folder / "ledger_python.json"
    file.write_text(text, encoding="utf-8")
    try:
        return ledger_io.read_rows(file)
    except ledger_io.LedgerError as err:
        logging.warning("refused: %s", err)
        return "error"


def written(case):
    file = folder / "deep" / "python.json"
    ledger_io.write_rows(file, case["rows"], version=case["version"])
    return [file.read_text(), file.stat().st_mode & 0o777]


def key(text):
    file = folder / "key_python"
    file.write_text(text, encoding="utf-8")
    found = ledger_io.read_key(file)
    return None if found is None else list(found)


def is_locked():
    with Path(job["lock"]).open("w") as handle:
        try:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as err:
            logging.warning("refused: %s", err)
            return True
    return False


json.dump(
    {
        "here": store.__file__,
        "stores": [run(at, case) for at, case in enumerate(job["stores"])],
        "ledgers": [ledger(text) for text in job["ledgers"]],
        "folder": ledger_io.read_rows(folder / "none.json"),
        "written": [written(case) for case in job["written"]],
        "keys": [key(text) for text in job["keys"]],
        "locked": is_locked(),
    },
    sys.stdout,
)
