# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``python -m tutor module-state SUBJECT [--data DIR]``: each module's done flag.

One line per plan module: the latest signed row (what leetcode-guard reads),
then the cards' truth and, when the module is held, why (``N untaught``,
``taught with 0 reviews: <ids>``, ``flagged with 0 reviews: <ids>``; see
the review gate in :mod:`module_state`).
Reads only; writes nothing.
"""

from __future__ import annotations

import argparse
from pathlib import Path

from tutor.curriculum import module_rows, module_state
from tutor.ledger_io import default_paths, read_key, read_rows
from tutor.store import data_dir


def lines(root: Path, subject: str) -> list[str]:
    """The report's lines for ``subject`` under ``root``."""
    key = read_key(default_paths().key_file)
    path = root / "module_state.json"
    rows = read_rows(path) if key is not None and path.exists() else []
    signed = module_rows.latest(rows, key) if key is not None else {}
    out = []
    for module, status in module_state.statuses(root, subject).items():
        was = signed.get((subject, module))
        flag = {True: "done", False: "not done", None: "no row"}[was]
        why = status.why()
        held = f" (held: {why})" if why else ""
        out.append(f"{module}: {flag}{held}  [{len(status.live)} live]")
    return out


def main(argv: list[str]) -> int:
    """CLI entry: print :func:`lines`."""
    parser = argparse.ArgumentParser(prog="python -m tutor module-state")
    parser.add_argument("subject")
    parser.add_argument("--data", type=Path, default=None, help="data dir")
    args = parser.parse_args(argv)
    for line in lines(args.data or data_dir(), args.subject):
        print(line)
    return 0
