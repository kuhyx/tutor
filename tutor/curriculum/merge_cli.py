# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``python -m tutor merge-subjects --into ID --title T SRC SRC... [--dry-run]``.

Merges whole subjects into one new subject (:mod:`tutor.curriculum.merge`
builds it). Refused, exit 2 and nothing written, when:

* any file of the data dir names a source or ``--into`` (:func:`references`):
  ``log.jsonl`` (events are immutable and keyed on the subject, so a subject
  with history never merges), session and rework transcripts,
  ``module_state.json``, ``review_due.json``, post-mortems, redraft runs...;
  ``subjects/``, ``backups/`` and ``subject_merges.json`` are not read;
* ``--into`` exists or a source is not an active subject with an approved
  plan, has a ``generating`` module or holds an unknown file;
* (not on ``--dry-run``) a reply is in flight (``redraft_task``'s rule, as the
  deploy script's), or the data dir is the live one and the live release
  cannot serve a merged subject yet (no ``merge.py`` in it: deploy first, its
  16 KB plan cap would fail every fold that writes the merged plan), or a
  source changed between reading and moving it.

Otherwise, under ``merge.lock`` and the subject store's lock: the merged
subject is written to a temp dir and renamed into ``subjects/``; each source
dir moves unchanged to ``backups/merge-<time>-<into>/`` with ``UNDO.txt``;
one ``subject_archive`` event per source goes to the log (the existing
removal: the worker deletes ``subjects/<src>`` from RTDB and bumps
``rev.catalog``, so Home drops it everywhere; ids stay taken); and
``subject_merges.json`` maps each source to ``--into`` (the worker points a
stale ``prefs.current_subject`` at it). ``--data DIR`` runs on a copy.
"""

from __future__ import annotations

import argparse
import logging
import os
from pathlib import Path
import re
import shutil
import sys
import time
from typing import TYPE_CHECKING, Final

from tutor.curriculum import merge
from tutor.curriculum.archive import subject_event
from tutor.curriculum.context import Context
from tutor.curriculum.errors import RequestError
from tutor.curriculum.eventlog import ARCHIVE
from tutor.curriculum.records import bad
from tutor.curriculum.subject_store import LOCK
from tutor.ledger_io import exclusive
from tutor.relay.redraft_task import reply_in_flight
from tutor.store import data_dir

if TYPE_CHECKING:
    from collections.abc import Callable

    from tutor.curriculum.subject_store import SubjectStore

LOCK_FILE: Final = "merge.lock"
UNDO_FILE: Final = "UNDO.txt"
# Not read: subject dirs never name another subject (and quote prose and
# URLs), backups are old copies, the map and the lock are the merge's own.
_SKIP: Final = frozenset({"subjects", "backups", merge.MAP_FILE, LOCK_FILE})
_SHOWN: Final = 5  # referencing files listed per id
_logger = logging.getLogger(__name__)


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


def snapshot(store: SubjectStore, sources: list[str]) -> dict[str, bytes]:
    """Every source file's bytes (what the merge read)."""
    return {
        f"{s}/{p.name}": p.read_bytes()
        for s in sources
        for p in sorted(store.dir(s).iterdir())
    }


def _refuse_history(root: Path, into: str, sources: list[str]) -> None:
    found = references(root, [*sources, into])
    if found:
        lines = [
            f"{i}: {', '.join(found[i][:_SHOWN])}"
            + (f" (+{len(found[i]) - _SHOWN} more)" if len(found[i]) > _SHOWN else "")
            for i in sorted(found)
        ]
        msg = "these files name a subject of the merge: " + "; ".join(lines)
        raise bad(msg)


def prepare(
    ctx: Context, into: str, title: str, goal: str | None, sources: list[str]
) -> tuple[merge.Merged, list[merge.Part], dict[str, bytes]]:
    """Read, check and build; nothing written. ``bad_request`` when refused."""
    store = ctx.subjects
    if (
        into in sources
        or store.dir(into).exists()
        or into in merge.redirects(ctx.data_dir)
    ):
        msg = f"{into} already exists, or was merged away; pick a new id"
        raise bad(msg)
    unique = list(dict.fromkeys(sources))
    for source in unique:
        store.need_meta(source)  # unknown -> bad_request, before any read
    before = snapshot(store, unique)  # first: a later change refuses the move
    parts = [merge.read(store, s) for s in unique]
    _refuse_history(ctx.data_dir, into, unique)
    built = merge.build(
        into, title, goal or merge.default_goal(title, parts), parts, ctx.clock()
    )
    return built, parts, before


def live_release_ready(root: Path) -> bool:
    """False on the live data dir while the live release predates merging."""
    home = Path.home()
    if root.resolve() != (home / ".local/share/tutor").resolve():
        return True
    release = home / ".local/lib/tutor-live/current"
    return (release / "tutor/curriculum/merge.py").is_file()


def backup_dir(root: Path, into: str, now_ms: int) -> Path:
    """``backups/merge-<time>-<into>/``, not yet created; never an existing one."""
    stamp = time.strftime("%Y%m%d-%H%M%S", time.localtime(now_ms / 1000))
    target = root / "backups" / f"merge-{stamp}-{into}"
    n = 1
    while target.exists():
        n += 1
        target = target.with_name(f"merge-{stamp}-{into}-{n}")
    return target


def undo_note(
    root: Path, backup: Path, merged: merge.Merged, parts: list[merge.Part]
) -> str:
    """``UNDO.txt``: what moved where and how to put it back."""
    into, sources = merged.subject, [p.subject for p in merge.ordered(parts)]
    tool = ".venv/bin/python -m tutor subject"
    lines = [
        f"merge-subjects: {', '.join(sources)} -> {into} (data dir {root}).",
        "The source dirs here are byte-identical to what was merged.",
        "",
        f"Undo, while {into} has no history (nothing taught, reviewed or flagged",
        "in it), from a tutor checkout:",
        f"  {tool} archive {into} --data {root}",
        f"  mv {root}/subjects/{into} {backup}/{into}.merged",
    ]
    for source in sources:
        lines += [
            f"  mv {backup}/{source} {root}/subjects/{source}",
            f"  {tool} unarchive {source} --data {root}",
        ]
    lines += [
        f"then remove {', '.join(sources)} from {root}/{merge.MAP_FILE}.",
        "The live worker re-publishes the sources and removes the merged",
        "subject from every device on its next sync (within a minute).",
        "",
        "Each source's own plan notes:",
    ]
    lines += [f"  {p.subject}: {p.plan.notes}" for p in merge.ordered(parts)]
    return "\n".join(lines) + "\n"


def apply(
    ctx: Context,
    merged: merge.Merged,
    parts: list[merge.Part],
    before: dict[str, bytes],
) -> Path:
    """Write the merged subject, move the sources away; returns the backup dir."""
    root, store = ctx.data_dir, ctx.subjects
    sources = [p.subject for p in parts]
    with exclusive(root / LOCK_FILE), LOCK:
        target = store.dir(merged.subject)
        if target.exists():
            msg = f"{merged.subject} appeared meanwhile; nothing written"
            raise bad(msg)
        tmp = store.base / f".merge-{merged.subject}.tmp"
        shutil.rmtree(tmp, ignore_errors=True)  # a crashed run's, never published
        merge.write(merged, tmp)
        if snapshot(store, sources) != before:
            shutil.rmtree(tmp)
            msg = "a source changed while merging (the live server?); nothing written"
            raise bad(msg)
        backup = backup_dir(root, merged.subject, ctx.clock())
        backup.mkdir(parents=True)
        (backup / UNDO_FILE).write_text(
            undo_note(root, backup, merged, parts), encoding="utf-8"
        )
        tmp.rename(target)
        for source in sources:
            store.dir(source).rename(backup / source)
        at = ctx.clock()
        ctx.log.append(
            [subject_event(ARCHIVE, s, dev=ctx.device, at=at) for s in sources]
        )
        merge.remember(root, sources, merged.subject)
    return backup


def plan_lines(
    merged: merge.Merged, parts: list[merge.Part], backup: Path
) -> list[str]:
    """The changes, one line each (the dry run's plan)."""
    into = merged.subject
    lines = [
        f"write subjects/{into}/ ({', '.join(sorted(merged.files()))})",
        *(f"move subjects/{p.subject} -> {backup}/{p.subject}" for p in parts),
        f"write {backup}/{UNDO_FILE}",
        (
            f"append {len(parts)} subject_archive events to log.jsonl (the "
            "worker deletes subjects/<source> from RTDB, bumps rev.catalog)"
        ),
        (
            f"map each source -> {into} in {merge.MAP_FILE} (the worker points "
            f"prefs.current_subject at {into} when it names a source)"
        ),
    ]
    return merge.summary(merged, parts) + ["changes:"] + [f"  {x}" for x in lines]


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="python -m tutor merge-subjects", description=__doc__
    )
    parser.add_argument("sources", nargs="+", help="the subject ids to merge")
    parser.add_argument("--into", required=True, help="the new subject's id")
    parser.add_argument("--title", required=True, help="the new subject's title")
    parser.add_argument("--goal", default=None, help="default: title + source titles")
    parser.add_argument("--dry-run", action="store_true", help="print, write nothing")
    parser.add_argument("--data", type=Path, default=None, help="data dir")
    return parser


def _run(ctx: Context, args: argparse.Namespace) -> list[str]:
    merged, parts, before = prepare(
        ctx, args.into, args.title, args.goal, list(args.sources)
    )
    if args.dry_run:
        backup = backup_dir(ctx.data_dir, args.into, ctx.clock())
        return ["dry run, nothing written", *plan_lines(merged, parts, backup)]
    if reply_in_flight(ctx.data_dir / "sessions", time.time()):
        msg = "a reply is in flight; run it again once the tutor has answered"
        raise bad(msg)
    if not live_release_ready(ctx.data_dir):
        msg = (
            "the live release cannot serve a merged subject yet; deploy this "
            "checkout first (scripts/deploy.sh), then merge"
        )
        raise bad(msg)
    backup = apply(ctx, merged, parts, before)
    return [
        "merged",
        *plan_lines(merged, parts, backup),
        f"undo: {backup / UNDO_FILE}",
    ]


def main(argv: list[str], make: Callable[[Path], Context] = Context) -> int:
    """CLI entry (``__main__.TOOLS``); 2 when refused."""
    args = _parser().parse_args(argv)
    ctx = make(args.data or data_dir())
    try:
        lines = _run(ctx, args)
    except RequestError as err:
        _logger.warning("merge-subjects refused: %s", err.message)
        sys.stdout.write(f"refused: {err.message}\n")
        return 2
    sys.stdout.write("\n".join(lines) + "\n")
    return 0
