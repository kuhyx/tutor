"""What the Python tutor pays for the Anki reviews of each collection."""

import json
import logging
import os
from pathlib import Path
import sys

from tutor import anki, anki_collection
from tutor.anki_collection import AnkiError

logging.disable(logging.CRITICAL)
JOB = json.load(sys.stdin)
os.environ["TUTOR_KEY"] = JOB["key"]


def found_in(source, since):
    """The reviews that count, or that the collection is no good."""
    try:
        with anki_collection.snapshot(source) as copy:
            return [list(one) for one in anki_collection.reviews(copy, since)]
    except AnkiError as err:
        logging.warning("refused, as in Dart: %s", err)
        return "refused"


def status(now, source):
    """What the Sync button gets."""
    try:
        return anki.status(now, source)
    except AnkiError as err:
        logging.warning("refused, as in Dart: %s", err)
        return "refused"


out = []
for case in JOB["cases"]:
    os.environ["TUTOR_DATA"] = case["root"]
    source = Path(case["collection"])
    said = [status(case["now"] + later, source) for later in (0, 1)]
    out.append([found_in(source, case["since"]), *said])
json.dump(out, sys.stdout)
