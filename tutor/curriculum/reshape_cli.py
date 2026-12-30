# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``python -m tutor reshape-subject ID --plan FILE [--cards-from DIR] [--dry-run]``.

Gives an approved subject other modules; its cards keep their ids and
history (:mod:`tutor.curriculum.reshape` builds it and documents the plan
file). Refused, exit 2 and nothing written, when the plan file is wrong (a
live card with no module, an unknown card, a ``requires`` on a later module),
a module is ``generating``, the subject is a LeetCode one (its modules are
keyed in other files), a reply is in flight, or the subject changed between
reading and writing.

To draft the new modules before the learner sees them: run it on a copy of the
data dir (``--data COPY``), draft there, then run it on the live one with
``--cards-from COPY``: the copy's new cards come along, every excerpt checked
again. Otherwise, under ``merge.lock`` and the store's lock: the old subject
dir is copied to ``backups/reshape-<time>-<id>/`` with ``UNDO.txt``, then the
new files are committed (``rev`` + 1, so the live worker publishes them).
"""

from __future__ import annotations

import argparse
import json
import logging
from pathlib import Path
import shutil
import sys
import time
from typing import TYPE_CHECKING

from tutor.curriculum import module_state, paths, reshape
from tutor.curriculum.context import Context
from tutor.curriculum.errors import RequestError
from tutor.curriculum.merge_checks import LOCK_FILE
from tutor.curriculum.merge_cli import snapshot
from tutor.curriculum.merge_undo import UNDO_FILE
from tutor.curriculum.records import bad
from tutor.curriculum.subject_store import LOCK, Change, read_json, write_json
from tutor.curriculum.theory_phase import GATED
from tutor.curriculum.webpages import PINS_FILE
from tutor.ledger_io import exclusive
from tutor.relay.redraft_task import reply_in_flight
from tutor.store import data_dir

if TYPE_CHECKING:
    from collections.abc import Callable
    from typing import Any

_logger = logging.getLogger(__name__)


def _shape(path: Path) -> dict[str, Any]:
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as err:
        msg = f"cannot read the plan file {path}: {err}"
        raise bad(msg) from err
    if not isinstance(raw, dict):
        msg = f"{path} is not a JSON object"
        raise bad(msg)
    return raw


def _paths(ctx: Context, copy: Context | None, subject: str, new: list[str]) -> None:
    """The copy's interrogation paths of its new cards come along."""
    there = read_json(copy.subjects.dir(subject) / paths.FILE, {}) if copy else {}
    mine = read_json(ctx.subjects.dir(subject) / paths.FILE, {})
    if isinstance(there, dict) and isinstance(mine, dict):
        add = {cid: there[cid] for cid in new if cid in there}
        if add:
            write_json(ctx.subjects.dir(subject) / paths.FILE, mine | add)


def apply(
    ctx: Context,
    subject: str,
    shaped: reshape.Shaped,
    before: dict[str, bytes],
    copy: Context | None,
) -> Path:
    """Back the subject up and write its new shape; returns the backup dir."""
    root, where = ctx.data_dir, ctx.subjects.dir(subject)
    stamp = time.strftime("%Y%m%d-%H%M%S", time.localtime(ctx.clock() / 1000))
    backup = root / "backups" / f"reshape-{stamp}-{subject}"
    with exclusive(root / LOCK_FILE), LOCK:
        if snapshot(ctx.subjects, [subject]) != before:
            msg = "the subject changed meanwhile (the live server?); nothing written"
            raise bad(msg)
        shutil.copytree(where, backup / subject)
        (backup / UNDO_FILE).write_text(
            f"reshape-subject {subject} (data dir {root}): its old files.\n"
            "Undo: copy them back, then set rev in meta.json above the present\n"
            "one's (a lower rev is never published). Cards taught since the\n"
            "reshape that are not here then name no card.\n"
            f"  cp {backup / subject}/* {where}/\n",
            encoding="utf-8",
        )
        write_json(where / PINS_FILE, shaped.pins)
        _paths(ctx, copy, subject, shaped.new)
        ctx.subjects.commit(
            subject,
            ctx.subjects.need_meta(subject),
            Change(plan=shaped.plan, cards=shaped.cards, profile=shaped.profile),
        )
    return backup


def _run(
    ctx: Context, args: argparse.Namespace, make: Callable[[Path], Context]
) -> list[str]:
    subject = args.subject
    if subject in GATED or subject in module_state.SUBJECTS:
        msg = f"{subject}'s modules are keyed in other files; it cannot be reshaped"
        raise bad(msg)
    ctx.subjects.need_meta(subject)
    before = snapshot(ctx.subjects, [subject])  # first: a later change refuses
    copy = make(args.cards_from) if args.cards_from else None
    live = ctx.subjects.cards(subject)
    extra = reshape.drafted(copy, subject, live) if copy else None
    shaped = reshape.build(ctx, subject, _shape(args.plan), extra)
    lines = [
        f"{m.id}: {m.status}, {m.cards} cards" + (" (ahead)" if m.pregenerated else "")
        for m in shaped.plan.modules
    ]
    lines.append(
        f"{len(shaped.plan.modules)} modules; {len(shaped.moved)} of {len(live)} "
        f"cards move, {len(shaped.new)} new"
    )
    if args.dry_run:
        return ["dry run, nothing written", *lines]
    if reply_in_flight(ctx.data_dir / "sessions", time.time()):
        msg = "a reply is in flight; run it again once the tutor has answered"
        raise bad(msg)
    backup = apply(ctx, subject, shaped, before, copy)
    return ["reshaped", *lines, f"undo: {backup / UNDO_FILE}"]


def main(argv: list[str], make: Callable[[Path], Context] = Context) -> int:
    """CLI entry (``__main__.TOOLS``); 2 when refused."""
    parser = argparse.ArgumentParser(
        prog="python -m tutor reshape-subject", description=__doc__
    )
    parser.add_argument("subject", help="the subject's id")
    parser.add_argument("--plan", type=Path, required=True, help="the plan file")
    parser.add_argument("--cards-from", type=Path, default=None, help="a drafted copy")
    parser.add_argument("--dry-run", action="store_true", help="print, write nothing")
    parser.add_argument("--data", type=Path, default=None, help="data dir")
    args = parser.parse_args(argv)
    try:
        lines = _run(make(args.data or data_dir()), args, make)
    except RequestError as err:
        _logger.warning("reshape-subject refused: %s", err.message)
        sys.stdout.write(f"refused: {err.message}\n")
        return 2
    sys.stdout.write("\n".join(lines) + "\n")
    return 0
