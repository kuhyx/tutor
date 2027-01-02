"""What ``tutor.practice.repos`` of Python reads, for ``repos_twin_test.dart``."""

import json
import logging
import os
import sys

JOB = json.load(sys.stdin)
os.environ.update(JOB["env"])

from tutor.practice import repos

logging.disable(logging.CRITICAL)


def said(call, *args):
    """The answer, or why it is refused."""
    try:
        return call(*args)
    except repos.RepoError as exc:
        logging.warning("refused: %s", exc)
        return ["refused", str(exc)]


CALLS = {
    "file": repos.read_file,
    "commit": repos.read_commit,
    "snapshot": repos.snapshot,
}
answers = [said(CALLS[name], *args) for name, *args in JOB["calls"]]
json.dump([[[r.name, r.last] for r in repos.listing()], *answers], sys.stdout)
