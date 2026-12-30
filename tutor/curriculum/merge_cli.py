# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``python -m tutor merge-subjects --into ID --title T SRC SRC... [--dry-run]``.

Merges whole subjects into one new subject (:mod:`tutor.curriculum.merge`
builds it). Refused, exit 2 and nothing written, when:

* any file of the data dir names a source or ``--into``
  (:func:`.merge_checks.references`):
  ``log.jsonl`` (events are immutable and keyed on the subject, so a subject
  with history never merges), session and rework transcripts,
  ``module_state.json``, ``review_due.json``, post-mortems, redraft runs...;
  ``subjects/``, ``backups/`` and ``subject_merges.json`` are not read;
* ``--into`` exists or a source is not an active subject with an approved
  plan, has a ``generating`` module or holds an unknown file;
* (not on ``--dry-run``) a reply is in flight (``redraft_task``'s rule, as the
  deploy script's), or the data dir is the live one and the live release
  cannot serve a merged subject yet (no ``absorb.py`` in it: deploy first, its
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

``--into`` may be one of the sources: it keeps its id, files and history and
absorbs the others, which may then have a history too (:mod:`.absorb` copies
it). Files that only record the past (``merge_checks._PAST``) may name an absorbed
subject; anything else, another subject that ``needs`` it or a session open on
it (used in the last day; an older one was left) refuses. The survivor's old
dir goes to the backup as well.
"""

from __future__ import annotations

import argparse
import logging
from pathlib import Path
import shutil
import sys
import time
from typing import TYPE_CHECKING

from tutor.curriculum import absorb, draw_ledger, merge, module_state, review_due
from tutor.curriculum.archive import subject_event
from tutor.curriculum.context import Context
from tutor.curriculum.errors import RequestError
from tutor.curriculum.eventlog import ARCHIVE
from tutor.curriculum.merge_checks import LOCK_FILE, refuse_history, refuse_ties
from tutor.curriculum.merge_undo import UNDO_FILE, backup_dir, undo_note
from tutor.curriculum.records import bad
from tutor.curriculum.subject_store import LOCK
from tutor.ledger_io import exclusive
from tutor.relay.redraft_task import reply_in_flight
from tutor.store import data_dir

if TYPE_CHECKING:
    from collections.abc import Callable
    from typing import Any

    from tutor.curriculum.subject_store import SubjectStore

_logger = logging.getLogger(__name__)


def snapshot(store: SubjectStore, sources: list[str]) -> dict[str, bytes]:
    """Every source file's bytes (what the merge read)."""
    return {
        f"{s}/{p.name}": p.read_bytes()
        for s in sources
        for p in sorted(store.dir(s).iterdir())
    }


def history(ctx: Context, into: str, parts: list[merge.Part]) -> list[dict[str, Any]]:
    """The absorbed subjects' events as ``into``'s, checked; none for a new id."""
    absorbed = {p.subject for p in parts} - {into}
    if len(absorbed) == len(parts):
        return []
    events = ctx.log.read()
    skip = absorb.skipped(events, into, absorb.drop_twins(parts, into)[1])
    copied = absorb.copies(events, into, absorbed, skip, ctx.clock())
    absorb.verify(events, copied, into, absorbed, skip)
    return copied


def prepare(
    ctx: Context, into: str, title: str, goal: str | None, sources: list[str]
) -> tuple[merge.Merged, list[merge.Part], dict[str, bytes]]:
    """Read, check and build; nothing written. ``bad_request`` when refused."""
    store = ctx.subjects
    if into not in sources and (
        store.dir(into).exists() or into in merge.redirects(ctx.data_dir)
    ):
        msg = f"{into} already exists, or was merged away; pick a new id"
        raise bad(msg)
    unique = list(dict.fromkeys(sources))
    for source in unique:
        store.need_meta(source)  # unknown -> bad_request, before any read
    before = snapshot(store, unique)  # first: a later change refuses the move
    parts = [merge.read(store, s) for s in unique]
    refuse_history(ctx.data_dir, into, unique)
    refuse_ties(ctx, into, unique)
    goal = goal or merge.default_goal(title, parts)
    if into not in unique:
        return merge.build(into, title, goal, parts, ctx.clock()), parts, before
    settled, _ = absorb.drop_twins(parts, into)
    built = merge.build(into, title, goal, settled, ctx.clock())
    survivor = next(p for p in parts if p.subject == into)
    return merge.survive(built, survivor), parts, before


def live_release_ready(root: Path) -> bool:
    """False on the live data dir while the live release predates merging."""
    home = Path.home()
    if root.resolve() != (home / ".local/share/tutor").resolve():
        return True
    release = home / ".local/lib/tutor-live/current"
    return (release / "tutor/curriculum/absorb.py").is_file()


def apply(
    ctx: Context,
    merged: merge.Merged,
    parts: list[merge.Part],
    before: dict[str, bytes],
) -> Path:
    """Write the merged subject, move the sources away; returns the backup dir."""
    root, store = ctx.data_dir, ctx.subjects
    sources, into = [p.subject for p in parts], merged.subject
    gone = [s for s in sources if s != into]
    with exclusive(root / LOCK_FILE), LOCK:
        target = store.dir(into)
        if into not in sources and target.exists():
            msg = f"{merged.subject} appeared meanwhile; nothing written"
            raise bad(msg)
        copied = history(ctx, into, parts)  # may refuse: before any write
        tmp = store.base / f".merge-{merged.subject}.tmp"
        shutil.rmtree(tmp, ignore_errors=True)  # a crashed run's, never published
        merge.write(merged, tmp)
        if snapshot(store, sources) != before:
            shutil.rmtree(tmp)
            msg = "a source changed while merging (the live server?); nothing written"
            raise bad(msg)
        backup = backup_dir(root, into, ctx.clock())
        backup.mkdir(parents=True)
        (backup / UNDO_FILE).write_text(
            undo_note(root, backup, merged, parts), encoding="utf-8"
        )
        if into in sources:
            target.rename(backup / into)
        tmp.rename(target)
        for source in gone:
            store.dir(source).rename(backup / source)
        at = ctx.clock()
        archived = [subject_event(ARCHIVE, s, dev=ctx.device, at=at) for s in gone]
        ctx.log.append([*archived, *copied])
        merge.remember(root, gone, into)
        _carry(ctx, merged, gone)
    return backup


def _carry(ctx: Context, merged: merge.Merged, gone: list[str]) -> None:
    """What is keyed on a subject outside its dir, for the merged one."""
    asked = {ref.partition("/")[::2] for ref in draw_ledger.asked(ctx)}
    ids = {c for s, c in asked if s in gone and c in merged.cards}
    draw_ledger.note(ctx, merged.subject, ids)
    for subject in {merged.subject, *gone} & module_state.SUBJECTS:
        at_s = ctx.clock() / 1000
        module_state.record(ctx.data_dir, subject, at_s, backfill_all=True)
        review_due.record(ctx.data_dir, subject, at_s)


def plan_lines(
    merged: merge.Merged, parts: list[merge.Part], backup: Path
) -> list[str]:
    """The changes, one line each (the dry run's plan)."""
    into = merged.subject
    gone = [p.subject for p in parts if p.subject != into]
    lines = [
        f"write subjects/{into}/ ({', '.join(sorted(merged.files()))})",
        *(f"move subjects/{p.subject} -> {backup}/{p.subject}" for p in parts),
        f"write {backup}/{UNDO_FILE}",
        (
            f"append {len(gone)} subject_archive events to log.jsonl (the "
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
    parser.add_argument(
        "--into", required=True, help="a new id, or a source's: it absorbs the others"
    )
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
        count = len(history(ctx, args.into, parts))
        lines = plan_lines(merged, parts, backup)
        extra = [f"  copy {count} events to {args.into}"] if count else []
        return ["dry run, nothing written", *lines, *extra]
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
