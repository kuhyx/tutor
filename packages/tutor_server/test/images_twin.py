"""What the Python picture search finds on a made-up Commons."""

import json
import logging
from pathlib import Path
import sys

from tutor import commons, images

job = json.load(sys.stdin)
asked = []


def get(url):
    """An answer picked by the address alone."""
    asked.append(url)
    at = sum(url.encode())
    if "/w/api.php?" not in url:
        return bytes(job["pictures"][at % len(job["pictures"])])
    return job["answers"][at % len(job["answers"])].encode()


commons.get = get
commons.time.sleep = lambda _seconds: None


def find(term, folder, now):
    """The picture, or why there is none."""
    try:
        image = images.fetch(term, folder, now)
    except commons.SearchError as exc:
        logging.getLogger(__name__).warning("refused: %s", exc)
        return str(exc)
    if image is None:
        return None
    return [image.to_json(), images.content_block(image, folder)]


said = []
for folder, steps in job["cases"]:
    asked.clear()
    found = [find(term, Path(folder), now) for term, now in steps]
    said.append([found, list(asked)])
words = [[sorted(commons.tokens(t)), commons.plain(t)] for t in job["texts"]]
json.dump({"said": said, "words": words}, sys.stdout)
