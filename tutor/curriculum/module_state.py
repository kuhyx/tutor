# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""C2: a module's done / not-done state, one signed row per flip.

leetcode-guard decides from these rows whether a unit's theory is done
(``DOCS-contract-module-state.md``). A module is done when it has at least one
live (not suspended) card and every live card is taught. The latest verified
row per (subject, module) wins; no row means not done.

The review gate (post-mortem prefix-sums: problems were solved while two
taught cards had never been reviewed): a module flips TO done only when every
taught card of it also has at least one kept review since it was taught. A
module already signed done is never flipped back by this rule (no past unit
reopens); only an untaught or new live card flips it back, as before.

:class:`WatchedStore` and :class:`WatchedLog` are what ``Context`` hands out,
so every card commit and every ``taught`` / ``untaught`` event of the
:data:`SUBJECTS` re-checks the truth, wherever it came from (teaching, a
generation, a regeneration, a split, an edit, a mirrored event).
:func:`backfill` writes the truth for every module at startup. A failed write
logs a warning and never reaches the caller: the commit or event it follows
has already landed.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import UTC, datetime
import json
import logging
import os
from pathlib import Path
import tempfile
from typing import TYPE_CHECKING, Any, Final

import earned_time

from tutor.curriculum import review_due
from tutor.curriculum.eventlog import EventLog
from tutor.curriculum.fold import fold
from tutor.curriculum.subject_store import SubjectStore
from tutor.ledger_io import (
    LedgerError,
    default_paths,
    exclusive,
    read_key,
    read_rows,
    write_rows,
)

if TYPE_CHECKING:
    from collections.abc import Callable, Iterable, Iterator

    from tutor.curriculum.records import Meta
    from tutor.curriculum.subject_store import Change

# The two gated LeetCode subjects and the SQL one (SPEC "Subjects").
SUBJECTS: Final = frozenset(
    {
        "leetcode-easy-algorithms-in-typescript",
        "javascript-and-pandas-for-leetcode-easy",
        "mysql-8-for-timed-sql-coding-tests-joins-and",
    }
)
KIND: Final = "module_state"
VERSION: Final = 1
_TEACHING: Final = frozenset({"taught", "untaught", "review", "flag"})
HELD_FILE: Final = "module_held.json"  # display-only, unsigned (C2 "Held")
HELD_VERSION: Final = 1
# The review gate is on in production; most tests about other rules turn it
# off (``tutor/tests/conftest.py``) so "taught" alone still flips a module.
REVIEW_GATE = True
_logger = logging.getLogger(__name__)


@dataclass
class Status:
    """One module's cards against the done rule and the review gate."""

    live: list[str] = field(default_factory=list)
    untaught: list[str] = field(default_factory=list)
    unreviewed: list[str] = field(default_factory=list)  # taught, 0 reviews
    flagged: list[str] = field(default_factory=list)  # as unreviewed, but flagged
    help: list[str] = field(default_factory=list)  # as unreviewed, help asked

    @property
    def done(self) -> bool:
        """At least one live card and every live card taught."""
        return bool(self.live) and not self.untaught

    @property
    def ready(self) -> bool:
        """:attr:`done` and every taught card reviewed at least once (the gate).

        A card flagged at its current rev does not hold it (kuhy, 2026-12-07):
        the review queue skips it until an edit (rev + 1) clears the flag, and
        a broken card needs that fix, not a review. Once edited, it holds the
        gate again until reviewed, unless the module is already signed done.
        A card kuhy asked struggle help for (:func:`helped`) does not hold it
        either: nothing the tutor still owes blocks the guard (kuhy, same day).
        """
        return self.done and not self.unreviewed

    def why(self) -> str:
        """Why the module is held; "" when it is ready."""
        if not self.live:
            return "no live card"
        parts = [f"{len(self.untaught)} untaught"] if self.untaught else []
        if self.unreviewed:
            ids = ", ".join(self.unreviewed)
            parts.append(f"taught with 0 reviews: {ids}")
        if self.flagged:
            parts.append(f"flagged with 0 reviews: {', '.join(self.flagged)}")
        if self.help:
            parts.append(f"help asked, 0 reviews: {', '.join(self.help)}")
        return "; ".join(parts)

    def held(self) -> dict[str, list[str]]:
        """The four id lists of :data:`HELD_FILE` (each id in one list only)."""
        return {
            "untaught": list(self.untaught),
            "unreviewed": list(self.unreviewed),
            "flagged": list(self.flagged),
            "help": list(self.help),
        }


def _starts(sessions: Path) -> Iterator[dict[str, Any]]:
    """The ``start`` event of every transcript (a bad first line is logged)."""
    for path in sorted(sessions.glob("*.jsonl")) if sessions.is_dir() else []:
        with path.open(encoding="utf-8") as handle:
            line = handle.readline()
        try:
            first = json.loads(line or "{}")
        except json.JSONDecodeError as exc:
            _logger.warning("held: %s has a bad first line: %s", path.name, exc)
            continue
        if isinstance(first, dict) and first.get("type") == "start":
            yield {**first, "sid": path.stem}


def helped(root: Path, subject: str) -> tuple[set[str], dict[str, int]]:
    """Struggle-help sessions of ``subject``: their ids, and card -> last start.

    A struggle session (``tutor.struggle``) starts with ``"struggle": true``;
    its start time is ``logged_at`` in ms.
    """
    sids: set[str] = set()
    asked: dict[str, int] = {}
    for start in _starts(root / "sessions"):
        if start.get("struggle") is not True or start.get("subject") != subject:
            continue
        sids.add(start["sid"])
        logged = start.get("logged_at")
        if isinstance(logged, str) and isinstance(card := start.get("card"), str):
            at = int(datetime.fromisoformat(logged).timestamp() * 1000)
            asked[card] = max(asked.get(card, 0), at)
    return sids, asked


def statuses(root: Path, subject: str) -> dict[str, Status]:
    """Plan module id -> its :class:`Status`, from the cards and the raw log.

    The log is not masked by archiving: hiding a subject is not un-teaching it.
    """
    store = SubjectStore(root)
    plan = store.plan(subject)
    out: dict[str, Status] = {m.id: Status() for m in plan.modules} if plan else {}
    events = [e for e in EventLog(root).read() if e.get("s") == subject]
    folded = fold(events)
    sids, asked = helped(root, subject)
    for cid, rec in sorted(store.cards(subject).items()):
        if rec.suspended or rec.module not in out:
            continue
        found, card = out[rec.module], folded.card(subject, cid)
        found.live.append(cid)
        if not card.taught:
            found.untaught.append(cid)
        elif not card.reviews and card.flagged(rec.rev):
            found.flagged.append(cid)
        elif not card.reviews and (
            card.session in sids or asked.get(cid, -1) >= (card.taught_at or 0)
        ):
            found.help.append(cid)  # re-taught in, or asked for, struggle help
        elif not card.reviews:
            found.unreviewed.append(cid)
    return out


def truth(root: Path, subject: str) -> dict[str, bool]:
    """Plan module id -> done (every live card taught; no review gate)."""
    return {m: s.done for m, s in statuses(root, subject).items()}


def _latest(rows: list[object], key: bytes) -> dict[tuple[str, str], bool]:
    """(subject, module) -> ``done`` of its last verified row, in file order."""
    out: dict[tuple[str, str], bool] = {}
    for row in rows:
        if not isinstance(row, dict) or row.get("kind") != KIND:
            continue
        detail = row.get("detail")
        if isinstance(detail, dict) and earned_time.verified(row, key):
            ref = (str(detail.get("subject")), str(detail.get("module")))
            out[ref] = detail.get("done") is True
    return out


def latest(rows: list[object], key: bytes) -> dict[tuple[str, str], bool]:
    """Public :func:`_latest`: what leetcode-guard reads, per (subject, module)."""
    return _latest(rows, key)


def _row(
    rows: list[object], ref: tuple[str, str], *, done: bool, at: float, key: bytes
) -> dict[str, Any]:
    """The signed row; ``n`` counts every row of ``ref``, verified or not."""
    prefix = f"state:{ref[0]}:{ref[1]}:"
    n = 1 + sum(
        isinstance(r, dict) and str(r.get("entry_id", "")).startswith(prefix)
        for r in rows
    )
    row: dict[str, Any] = {
        "kind": KIND,
        "entry_id": f"{prefix}{n}",
        "day": datetime.fromtimestamp(at, tz=UTC).astimezone().date().isoformat(),
        "detail": {"subject": ref[0], "module": ref[1], "done": done, "at": at},
    }
    row["hmac"] = str(earned_time.entry_signature(row, key))
    return row


def reconcile(
    root: Path, subject: str, at: float, *, backfill_all: bool = False
) -> list[dict[str, Any]]:
    """Append a row for each module whose truth differs from its latest row.

    ``backfill_all`` also writes the truth of a module with no verified row yet.
    Returns the rows written.

    Raises:
        LedgerError: ``module_state.json`` exists but is not a state file.
    """
    key = read_key(default_paths().key_file)
    if key is None:
        _logger.warning("module state of %s not recorded: no signing key", subject)
        return []
    path = root / "module_state.json"
    with exclusive(root / "module_state.lock"):
        rows = read_rows(path)
        latest = _latest(rows, key)
        fresh: list[dict[str, Any]] = []
        held: dict[str, dict[str, list[str]]] = {}
        for module, status in statuses(root, subject).items():
            was = latest.get((subject, module))
            # Signed done stays done while every live card is taught; a flip
            # to done also needs a review of every taught card (the gate).
            done = status.done if was is True or not REVIEW_GATE else status.ready
            if not done and status.live:  # no cards yet: nothing holds it
                held[module] = status.held()
            if was == done or (was is None and not done and not backfill_all):
                continue  # no flip (no row already reads as not done)
            ref = (subject, module)
            fresh.append(_row([*rows, *fresh], ref, done=done, at=at, key=key))
        if fresh:
            write_rows(path, [*rows, *fresh], version=VERSION)
        _write_held(root, subject, held)
    return fresh


def _write_held(
    root: Path, subject: str, held: dict[str, dict[str, list[str]]]
) -> None:
    """Replace ``subject``'s part of :data:`HELD_FILE` (lock held by the caller).

    Display-only for leetcode-guard: the modules not done now (no row, or
    a not-done row), each with the cards that hold it. A module that is
    done, or has no live card yet, is left out. An unreadable file is
    rewritten from scratch.
    """
    path = root / HELD_FILE
    subjects: object = {}
    if path.exists():
        try:
            body = json.loads(path.read_text(encoding="utf-8"))
            subjects = body["subjects"] if body.get("version") == HELD_VERSION else {}
        except (OSError, ValueError, TypeError, KeyError, AttributeError) as exc:
            _logger.warning("%s unreadable, rewritten: %s", path, exc)
    if not isinstance(subjects, dict):
        subjects = {}
    subjects[subject] = held
    fd, tmp = tempfile.mkstemp(dir=root, suffix=".tmp")
    with os.fdopen(fd, "w", encoding="utf-8") as handle:
        json.dump({"version": HELD_VERSION, "subjects": subjects}, handle, indent=1)
    Path(tmp).replace(path)


def record(root: Path, subject: str, at: float, *, backfill_all: bool = False) -> None:
    """:func:`reconcile`, a failure logged at warning and swallowed."""
    try:
        reconcile(root, subject, at, backfill_all=backfill_all)
    except (OSError, ValueError, LedgerError) as exc:
        _logger.warning("module state of %s not recorded: %s", subject, exc)


def backfill(root: Path, at: float) -> None:
    """Write the current truth of every module of :data:`SUBJECTS` not on file."""
    for subject in sorted(SUBJECTS):
        record(root, subject, at, backfill_all=True)


class WatchedStore(SubjectStore):
    """A subject store whose card commits re-check :data:`SUBJECTS`' modules."""

    def __init__(self, root: Path, clock: Callable[[], int]) -> None:
        """``clock`` is the context's, in ms."""
        super().__init__(root)
        self.clock = clock

    def commit(self, subject: str, meta: Meta, change: Change | None = None) -> Meta:
        """Commit, then record any flip the cards caused."""
        out = super().commit(subject, meta, change)
        if change is not None and subject in SUBJECTS:
            if change.cards is not None:
                record(self.root, subject, self.clock() / 1000)
            if change.cards is not None or change.plan is not None:
                review_due.record(self.root, subject, self.clock() / 1000)
        return out


class WatchedLog(EventLog):
    """An event log whose ``taught`` / ``untaught`` / ``review`` events re-check."""

    def __init__(self, root: Path, clock: Callable[[], int]) -> None:
        """``clock`` is the context's, in ms."""
        super().__init__(root)
        self.root = root
        self.clock = clock

    def append(self, events: Iterable[dict[str, Any]]) -> list[dict[str, Any]]:
        """Store the new events, then record any flip they caused."""
        fresh = super().append(events)
        for subject in sorted({str(e["s"]) for e in fresh if "s" in e} & SUBJECTS):
            if any(e["k"] in _TEACHING and e["s"] == subject for e in fresh):
                record(self.root, subject, self.clock() / 1000)
            review_due.record(self.root, subject, self.clock() / 1000)  # C4
        return fresh
