# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Where a merge puts the old subject dirs, and how to put them back."""

from __future__ import annotations

import time
from typing import TYPE_CHECKING, Final

from tutor.curriculum import merge

if TYPE_CHECKING:
    from pathlib import Path

UNDO_FILE: Final = "UNDO.txt"


def backup_dir(root: Path, into: str, now_ms: int) -> Path:
    """``backups/merge-<time>-<into>/``, not yet created; never an existing one."""
    stamp = time.strftime("%Y%m%d-%H%M%S", time.localtime(now_ms / 1000))
    target = root / "backups" / f"merge-{stamp}-{into}"
    n = 1
    while target.exists():
        n += 1
        target = target.with_name(f"merge-{stamp}-{into}-{n}")
    return target


def _undo_absorb(
    root: Path, backup: Path, merged: merge.Merged, sources: list[str]
) -> str:
    """``UNDO.txt`` when ``into`` was a source: its own old dir comes back."""
    into, tool = merged.subject, ".venv/bin/python -m tutor subject"
    gone = [s for s in sources if s != into]
    lines = [
        f"merge-subjects: {into} absorbed {', '.join(gone)} (data dir {root}).",
        "The dirs here are byte-identical to what was merged.",
        "",
        "Undo, from a tutor checkout. What was taught or reviewed in the absorbed",
        f"modules since the merge stays with {into} and is not given back; the",
        "copied events in log.jsonl stay and then name no card.",
        f"  mv {root}/subjects/{into} {backup}/{into}.merged",
        f"  mv {backup}/{into} {root}/subjects/{into}",
        f"  set rev in {root}/subjects/{into}/meta.json above the merged one's",
        "  (a lower rev is never published)",
    ]
    for source in gone:
        lines += [
            f"  mv {backup}/{source} {root}/subjects/{source}",
            f"  {tool} unarchive {source} --data {root}",
        ]
    lines.append(f"then remove {', '.join(gone)} from {root}/{merge.MAP_FILE}.")
    return "\n".join(lines) + "\n"


def undo_note(
    root: Path, backup: Path, merged: merge.Merged, parts: list[merge.Part]
) -> str:
    """``UNDO.txt``: what moved where and how to put it back."""
    into, sources = merged.subject, [p.subject for p in merge.ordered(parts)]
    tool = ".venv/bin/python -m tutor subject"
    if into in sources:
        return _undo_absorb(root, backup, merged, sources)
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
