# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``python -m tutor signed-state export|absorb FILE``: the signed rows as a file.

For the failover (system-maintenance ``bin/_failover_parts.py``): its encrypted
copy of the tutor's data carries the rows this PC could verify, and the PC that
takes over signs them again (:mod:`tutor.signed_state`).
"""

from __future__ import annotations

import argparse
import json
import logging
from pathlib import Path

from tutor.ledger_io import LedgerError
from tutor.signed_state import absorb, export

_logger = logging.getLogger(__name__)


def main(argv: list[str]) -> int:
    """Write the rows to FILE, or take them in from it; 1 when that failed."""
    parser = argparse.ArgumentParser(
        prog="python -m tutor signed-state", description=__doc__
    )
    parser.add_argument("action", choices=("export", "absorb"))
    parser.add_argument("file", type=Path)
    args = parser.parse_args(argv)
    try:
        if args.action == "export":
            text = json.dumps(export(), sort_keys=True)
            args.file.touch(mode=0o600)
            args.file.write_text(text, encoding="utf-8")
        else:
            absorb(json.loads(args.file.read_text(encoding="utf-8")))
    except (OSError, ValueError, LedgerError) as exc:
        _logger.warning("signed state: %s failed: %s", args.action, exc)
        return 1
    return 0
