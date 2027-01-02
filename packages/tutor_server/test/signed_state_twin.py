"""What the Python signed state gives out and takes in, for each case."""

import json
import logging
from pathlib import Path
import sys

from tutor import signed_state
from tutor.ledger_io import LedgerError, Paths

logging.disable(logging.CRITICAL)


def said(act):
    """Its answer, or why it is refused."""
    try:
        return act()
    except (LedgerError, ValueError) as err:
        logging.warning("refused, as in Dart: %s", err)
        return type(err).__name__


out = []
for case in json.load(sys.stdin):
    here, there = (
        Paths(data_dir=Path(case[side]), key_file=Path(case[side]) / "key")
        for side in ("from", "to")
    )
    sent = said(lambda: signed_state.export(here, since=case["since"]))
    state = case.get("state", sent)
    out.append(
        [
            sent,
            said(lambda: signed_state.absorb(state, there)),
            said(lambda: signed_state.absorb(state, there)),
        ]
    )
json.dump(out, sys.stdout)
