# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""What kuhy did on each problem of a finished unit, measured by code.

Reads leetcode-guard's display files (``history/<slug>.json``,
``attempts.json``) and the coach's ``lc_sessions`` the way ``rework_context``
does: anyone can edit them, so a bad file or row is left out, never raised.
They feed a report and a prompt, never a gate: the trigger (C6) and the
revision row (C7) are the only signed inputs.

One-shot (kuhy, 2026-11-23): no non-Accepted submission before the first
Accepted, and no coach hint (``rungs``) or ``revealed`` on the slug. A solve
is post-theory when its first Accepted comes after the unit's theory was
first done (every module's first signed ``done: true``, the latest of them).
Active minutes only rank effort. A solve with no beats (every pre-theory one)
gets an estimate (``estimated``): its submission timestamps, started at the
coach session that opened it or the unit's previous Accepted when either is
at most :data:`START_S` before the first submission; gaps over
:data:`START_S` do not count (no beats: thinking time between submissions
is unseen, so the beat gap :data:`GAP_S` would drop it all). Every failed submission is kept (status always; code deduped,
at most :data:`MAX_FAILS` per problem and :data:`MAX_FAIL_CHARS` in total).
A solve whose Accepted body equals (whitespace aside) an earlier Accepted
body of another slug of the unit is ``reuse_of`` that slug and never a
one-shot (post-mortem prefix-sums: find-pivot-index).
"""

from __future__ import annotations

from dataclasses import dataclass, field
from itertools import pairwise
import re
from typing import TYPE_CHECKING, Any, Final

from tutor import rework_context as rc
from tutor.curriculum import module_state
from tutor.postmortem import signed

if TYPE_CHECKING:
    from pathlib import Path

ACCEPTED: Final = "Accepted"
GAP_S: Final = 5 * 60  # the guard's ``_attempts.GAP_SECONDS``
MAX_CODE: Final = 1500
MAX_FAILS: Final = 6
MAX_FAIL_CHARS: Final = 8000
START_S: Final = 30 * 60
_ENTRY: Final = re.compile(r"\b(function|def|fun|func)\s+\w+")
_BEAT: Final = 2  # a beat is [unix_seconds, tab]
CODE_WAIT_S: Final = 24 * 3600  # after this, analyse without the missing code


@dataclass(frozen=True)
class Request:
    """A signed C6 row (or the dry-run row): the unit and the solves it claims."""

    unit: str
    subject: str
    modules: tuple[str, ...]
    at: float
    solves: tuple[str, ...]


def parse_request(row: dict[str, Any]) -> Request | None:
    """The row's request; ``None`` when its detail is malformed."""
    d = row.get("detail")
    if not isinstance(d, dict):
        return None
    unit, subject, at = d.get("unit"), d.get("subject"), d.get("at")
    mods, solves = d.get("modules"), d.get("solves")
    strs = (unit, subject)
    if not all(isinstance(s, str) and s for s in strs) or isinstance(at, bool):
        return None
    if not isinstance(at, int | float):
        return None
    if not isinstance(mods, list) or not isinstance(solves, list):
        return None
    if not all(isinstance(x, str) and rc.SLUG.fullmatch(x) for x in [*mods, *solves]):
        return None
    return Request(str(unit), str(subject), tuple(mods), float(at), tuple(solves))


@dataclass
class Solve:
    """One problem's measured story."""

    slug: str
    ac_at: int | None = None
    tries: int = 0  # non-Accepted submissions before the first Accepted
    statuses: list[str] = field(default_factory=list)
    code: str = ""  # the first Accepted's code
    failed_code: str = ""  # the last failing code before it
    failed_codes: list[str] = field(default_factory=list)  # every distinct one
    minutes: int | None = None
    estimated: bool = False  # minutes from submission times, not beats
    hints: int = 0
    revealed: bool = False
    post: bool = False
    reuse_of: str = ""
    times: list[int] = field(default_factory=list)  # submissions to the first AC
    started: int | None = None  # the coach session that opened it

    @property
    def one_shot(self) -> bool:
        """No miss, no hint, no reveal, no reused body before the first Accepted."""
        return self.ac_at is not None and not (
            self.tries or self.hints or self.revealed or self.reuse_of
        )

    @property
    def failed_statuses(self) -> list[str]:
        """The status of every submission before the first Accepted."""
        return [x for x in self.statuses if x != ACCEPTED]

    def row(self) -> dict[str, Any]:
        """The report's measured fields."""
        return {
            "slug": self.slug,
            "tries": self.tries,
            "minutes": self.minutes,
            "hints": self.hints,
            "revealed": self.revealed,
            "one_shot": self.one_shot,
            "phase": "post" if self.post else "pre",
            "ac_at": self.ac_at,
            "estimated": self.estimated,
            "reuse_of": self.reuse_of,
            "failed": self.failed_statuses,
        }


def _num(value: object) -> int:
    return int(value) if isinstance(value, int | float) else 0


def _subs(slug: str) -> list[dict[str, Any]]:
    raw = rc.read_file(rc.guard_dir() / "history" / f"{slug}.json")
    rows = rc.dict_rows(raw.get("submissions") if isinstance(raw, dict) else None)
    return sorted(rows, key=lambda r: _num(r.get("timestamp")))


def has_code(slug: str) -> bool:
    """Whether the mirror holds the code of an Accepted submission of ``slug``."""
    return any(
        r.get("status") == ACCEPTED and isinstance(r.get("code"), str) and r["code"]
        for r in _subs(slug)
    )


def _beats(slug: str, until: int | None) -> list[int]:
    raw = rc.read_file(rc.guard_dir() / "attempts.json")
    recs = rc.dict_rows(raw.get("records") if isinstance(raw, dict) else None)
    found = [
        _num(b[0])
        for rec in recs
        if rec.get("slug") == slug
        for b in rec.get("beats") or []
        if isinstance(b, list) and len(b) == _BEAT
    ]
    return sorted(t for t in found if t and (until is None or t <= until))


def minutes(beats: list[int], end: int | None) -> int | None:
    """Active minutes: gaps of at most :data:`GAP_S`; ``None`` with no beat."""
    if not beats:
        return None
    times = [*beats, end] if end is not None and end >= beats[-1] else beats
    return round(sum(b - a for a, b in pairwise(times) if b - a <= GAP_S) / 60)


def _coach(slug: str) -> tuple[int, bool, int | None]:
    """(hint rungs climbed, revealed, first session start) on ``slug``."""
    hints, revealed, starts = 0, False, []
    for state in rc.sessions_of(slug):
        rungs = state.get("rungs")
        hints += len(rungs) if isinstance(rungs, list) else 0
        revealed = revealed or state.get("revealed") is True
        starts.append(_num(state.get("created_ms")) // 1000)
    return hints, revealed, min((t for t in starts if t), default=None)


def _fails(before: list[dict[str, Any]]) -> list[str]:
    """Distinct failing codes, newest first, capped in count and size."""
    out: list[str] = []
    seen: set[str] = set()
    used = 0
    for row in reversed(before):
        code = _cap(row.get("code"))
        key = norm(code)
        if not key or key in seen or len(out) >= MAX_FAILS:
            continue
        if used + len(code) > MAX_FAIL_CHARS:
            break
        seen.add(key)
        used += len(code)
        out.append(code)
    return out


def norm(code: str) -> str:
    """``code`` with all whitespace removed (to compare failing codes)."""
    return "".join(code.split())


def body(code: str) -> str:
    """The solution body to compare: the first function name and whitespace go.

    Two LeetCode twins differ only in the entry point's name (``pivotIndex``
    and ``findMiddleIndex``), so that name is not part of the body.
    """
    return norm(_ENTRY.sub(r"\1", code, count=1))


def _cap(code: object) -> str:
    text = code if isinstance(code, str) else ""
    return text if len(text) <= MAX_CODE else text[:MAX_CODE] + "\n[...]"


def solve_of(slug: str, done_at: float | None) -> Solve:
    """``slug`` measured; ``done_at`` (seconds) splits pre- from post-theory."""
    subs = _subs(slug)
    first = next((i for i, r in enumerate(subs) if r.get("status") == ACCEPTED), None)
    found = Solve(slug)
    before = subs if first is None else subs[:first]
    found.tries = len(before)
    found.statuses = [str(r.get("status")) for r in subs[: (first or 0) + 1]]
    if first is not None:
        found.ac_at = _num(subs[first].get("timestamp")) or None
        found.code = _cap(subs[first].get("code"))
    if before:
        found.failed_code = _cap(before[-1].get("code"))
        found.failed_codes = _fails(before)
    upto = subs[: (first or 0) + 1]
    found.times = [t for r in upto if (t := _num(r.get("timestamp")))]
    found.minutes = minutes(_beats(slug, found.ac_at), found.ac_at)
    found.hints, found.revealed, found.started = _coach(slug)
    found.post = bool(done_at and found.ac_at and found.ac_at > done_at)
    return found


def _estimate(found: Solve, previous: int | None) -> None:
    if found.minutes is not None or not found.times:
        return
    first = found.times[0]
    starts = [t for t in (found.started, previous) if t and 0 <= first - t <= START_S]
    times = sorted([*([max(starts)] if starts else []), *found.times])
    if len(times) < _BEAT:  # one timestamp measures nothing
        return
    spent = sum(b - a for a, b in pairwise(times) if b - a <= START_S)
    found.minutes = max(1, round(spent / 60))
    found.estimated = True


def settle(solves: list[Solve]) -> list[Solve]:
    """Sort by first Accepted; estimate missing minutes; mark reused bodies."""
    solves.sort(key=lambda s: s.ac_at or 0)
    bodies: dict[str, str] = {}
    previous: int | None = None
    for found in solves:
        _estimate(found, previous)
        previous = found.ac_at or previous
        key = body(found.code)
        if found.ac_at is None or not key or found.code == "(not mirrored)":
            continue
        if key in bodies and bodies[key] != found.slug:
            found.reuse_of = bodies[key]
        bodies.setdefault(key, found.slug)
    return solves


def theory_done_at(root: Path, subject: str, modules: tuple[str, ...]) -> float | None:
    """When the unit's theory was first done: the latest module's first ``done``."""
    rows = signed.verified_rows(root / "module_state.json", module_state.KIND)
    firsts: dict[str, float] = {}
    for row in rows or []:
        d = row.get("detail") or {}
        mod, at = d.get("module"), d.get("at")
        if d.get("subject") != subject or d.get("done") is not True:
            continue
        if mod in modules and isinstance(at, int | float) and mod not in firsts:
            firsts[str(mod)] = float(at)
    if not modules or set(firsts) != set(modules):
        return None
    return max(firsts.values())
