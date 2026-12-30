# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""What refuses a merge: files, sessions and subjects that name a source.

The rules are in :mod:`tutor.curriculum.merge_cli`; here is how they are read.
"""

from __future__ import annotations

import os
from pathlib import Path
import re
from typing import TYPE_CHECKING, Final

from tutor import continuing
from tutor.curriculum import draw_ledger, merge, module_state, review_due
from tutor.curriculum.records import bad
from tutor.curriculum.source import SubjectSource
from tutor.store import Store

if TYPE_CHECKING:
    from tutor.curriculum.context import Context

LOCK_FILE: Final = "merge.lock"
# Not read: subject dirs never name another subject (and quote prose and
# URLs), backups are old copies, the map and the lock are the merge's own.
_SKIP: Final = frozenset({"subjects", "backups", merge.MAP_FILE, LOCK_FILE})
# What happened, not what is to come: an absorbed subject may stay named here.
_PAST: Final = frozenset(
    {
        "log.jsonl",
        "sessions",
        "requests_done.jsonl",
        "redraft",
        "ledger.json",
        draw_ledger.FILE,
        "module_state.json",
        module_state.HELD_FILE,
        review_due.FILE,
    }
)
_SHOWN: Final = 5  # referencing files listed per id
# A session with no word for this long was left: its card is taught anew.
_LEFT_MS: Final = 24 * 3600 * 1000


def references(root: Path, ids: list[str]) -> dict[str, list[str]]:
    """Id -> the data-dir files naming it as a value, a key part or a path part.

    An id counts between ``"``, ``/`` or ``:`` and one of those or ``.``
    (``"s": "car"``, ``state:car:m:1``, ``redraft/<run>/car/``, ``car.json``),
    never inside prose ("a car") or a longer id (``car-2``).
    """
    word = "|".join(re.escape(i) for i in ids)
    pattern = re.compile(rf'["/:]({word})["/:.]')
    found: dict[str, list[str]] = {}
    for top, dirs, files in os.walk(root):
        here = Path(top)
        dirs[:] = sorted(d for d in dirs if here != root or d not in _SKIP)
        for name in sorted(files):
            path = here / name
            if (here == root and name in _SKIP) or not path.is_file():
                continue  # a socket or a dangling link has no text either
            rel = str(path.relative_to(root))
            try:
                text = f"/{rel}\n" + path.read_bytes().decode("utf-8", "replace")
            except OSError as err:
                msg = f"cannot read {path} to look for the subjects: {err}"
                raise bad(msg) from err
            for hit in sorted(set(pattern.findall(text))):
                found.setdefault(hit, []).append(rel)
    return found


def refuse_history(root: Path, into: str, sources: list[str]) -> None:
    """``bad_request`` when a file names an id that goes (:data:`_PAST` may)."""
    if into in sources:
        found = {
            i: kept
            for i, files in references(root, [s for s in sources if s != into]).items()
            if (kept := [f for f in files if Path(f).parts[0] not in _PAST])
        }
    else:
        found = references(root, [*sources, into])
    if found:
        lines = [
            f"{i}: {', '.join(found[i][:_SHOWN])}"
            + (f" (+{len(found[i]) - _SHOWN} more)" if len(found[i]) > _SHOWN else "")
            for i in sorted(found)
        ]
        msg = "these files name a subject of the merge: " + "; ".join(lines)
        raise bad(msg)


def refuse_ties(ctx: Context, into: str, sources: list[str]) -> None:
    """No other subject may need one that goes, and no session be open on it."""
    gone = set(sources) - {into}
    for name in ctx.subjects.subjects():
        plan = ctx.subjects.plan(name) if name not in sources else None
        for module in plan.modules if plan else []:
            hit = sorted({r.partition("/")[0] for r in module.needs} & gone)
            if hit:
                msg = f"{name}/{module.id} needs {hit}; merge {name} too, or edit it"
                raise bad(msg)
    for source in sorted(gone) if into in sources else []:
        done = SubjectSource(Store(ctx.data_dir), ctx, source).done()
        path = continuing.open_session(ctx.data_dir / "sessions", source, done)
        if path is None:
            continue
        if ctx.clock() - path.stat().st_mtime * 1000 < _LEFT_MS:
            msg = f"session {path.stem} is open on {source}; finish or stop it first"
            raise bad(msg)
