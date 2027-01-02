"""The Python relay's pictures and diagrams for ``relay_media_twin_test.dart``."""

import json
import logging
from pathlib import Path
import sys

from tutor import commons
from tutor.relay import commons_url, media_out

logging.disable(logging.CRITICAL)
job = json.load(sys.stdin)
asked = []


def answer(url):
    """What Commons says to ``url``: the job's answers in turn."""
    asked.append(url)
    said = job["answers"][(len(asked) - 1) % len(job["answers"])]
    if said is None:
        msg = "away"
        raise OSError(msg)
    return said.encode()


commons.get = answer
json.dump(
    {
        "resolved": [commons_url.resolve(page) for page in job["pages"]],
        "asked": asked,
        "cache": commons_url.cache_path().read_text(encoding="utf-8"),
        "pictures": [
            media_out.image(raw, lambda page: page + "?x") for raw in job["pictures"]
        ],
        "diagrams": [
            media_out.diagrams_of(message, Path(job["folder"]))
            for message in job["messages"]
        ],
    },
    sys.stdout,
)
