"""What the Python wiki code finds on a made-up web."""

import json
import os
from pathlib import Path
import sys

from tutor import sources
from tutor.curriculum import wiki


job = json.load(sys.stdin)
asked = []


def fetch(url):
    """An answer picked by the address alone."""
    asked.append(url)
    return job["answers"][sum(url.encode()) % len(job["answers"])].encode()


said = []
for folder, titles, queries, urls in job["cases"]:
    os.environ["TUTOR_WIKI_CACHE"] = f"{folder}/wiki"
    # Read once, at the import: the variable alone leaves the real cache in use.
    sources.CACHE_DIR = Path(folder, "sources")
    Path(folder).mkdir(exist_ok=True)
    asked.clear()
    found = wiki.candidates(fetch, titles, queries)
    seeded = [wiki.seed(page) for page in found]
    for url in urls:
        wiki.reseed(fetch, url)
    said.append(
        {
            "found": [[p.host, p.title, p.text, p.exact, p.url] for p in found],
            "seeded": [[s.url, s.title, s.text] for s in seeded],
            "articles": [wiki.article(url) for url in urls],
            "asked": list(asked),
        }
    )
json.dump(said, sys.stdout)
