# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Take lines of a phone's session into this PC's ``sessions/<sid>.jsonl``.

The transcript itself is the commit point: a line is taken once it stands
there with its ``phone_n``, or in the side file ``phone_refused/`` when it is
not one the PC may count. Lines go in by one append with a ``phone_busy``
event before them, so a crash leaves either nothing of a batch or lines that
are already judged (:mod:`tutor.phone_credit`). No clock figure of the phone
is used: the PC replays the lines.
"""

from __future__ import annotations

from dataclasses import dataclass, field
import json
import logging
import math
import os
import time
from typing import TYPE_CHECKING, Any, Final

from tutor import feedback, history, phone_index, resume
from tutor.clock import OUTAGE_CAP, SEND_GRACE, joined
from tutor.phone_credit import BUSY, HANDOVER, phone_mark

if TYPE_CHECKING:
    from collections.abc import Callable, Iterable, Mapping
    from pathlib import Path

    from tutor.phone_credit import PhoneMark

REFUSED: Final = "phone_refused"
MAX_LINE: Final = 200_000  # characters of one line's JSON
# The events whose times the clock counts between.
_TIMED: Final = frozenset({"start", "learner", "tutor", "follow_up_open"})
_NOTES: Final = frozenset(
    {"resume", "next_card", "stop", "card_done_manual", HANDOVER, "error"}
    | {"image_check", "picture_guard", "preset", "prompt", "rate", "card_done_rewrite"}
)
_PC_ONLY: Final = frozenset({"credit", BUSY})
# A session last written longer ago than this has no answer window open now.
_REACH: Final = OUTAGE_CAP + SEND_GRACE
# A line is written a moment after its ``t``: this much over ``mono`` is no jump.
SLACK: Final = 5.0
_logger = logging.getLogger(__name__)


@dataclass(slots=True)
class _Cleaner:
    """Checks a session's lines in order; remembers what the next one needs."""

    dev: str
    started: bool = False
    handed: bool = False
    at: float = 0.0  # the last timed event
    pending: float | None = None  # an unanswered learner message
    mono: tuple[str, float] | None = None  # boot and monotonic s of ``at``
    foreign: str = ""  # why no line of this session may go in
    out: list[dict[str, Any]] = field(default_factory=list)

    def seen(self, event: dict[str, Any]) -> None:
        """Follow ``event``, which is (or now goes) in the transcript."""
        kind = event.get("type")
        self.started |= kind == "start"
        self.handed |= kind == HANDOVER
        if kind in _TIMED:
            self.mono = _mono(event)
            self.at = max(self.at, resume.event_time(event))
        if kind == "learner":
            self.pending = resume.event_time(event)
        elif kind in {"tutor", "next_card", "stop", "follow_up_open"}:
            self.pending = None

    def refusal(self, line: Any) -> str:
        """Why ``line`` may not go in (``""``: it may)."""
        if self.foreign:
            return self.foreign
        if self.handed:
            return "after the handover"
        if not isinstance(line, dict):
            return "not an object"
        kind = line.get("type")
        if kind in _PC_ONLY:
            return "only the PC writes this"
        if kind not in _TIMED | _NOTES:
            return "unknown type"
        if (kind == "start") == self.started:
            return "a second start" if self.started else "before the start"
        if len(json.dumps(line)) > MAX_LINE:
            return "too long"
        return "" if line_time(line) is not None else "no time"

    def _void(self, event: dict[str, Any]) -> list[float] | None:
        """The end of the gap before ``event`` that the monotonic time lacks.

        The whole gap, when either line has none or the phone started again.
        """
        if not self.at:
            return None
        now, before = _mono(event), self.mono
        passed = 0.0
        if now and before and now[0] == before[0]:
            passed = max(now[1] - before[1], 0.0)
        if event["t"] - self.at <= passed + SLACK:
            return None
        return [self.at + passed, event["t"]]

    def clean(self, line: dict[str, Any], n: int) -> dict[str, Any]:
        """``line`` as it goes in: marked, and with nothing the PC must decide."""
        event = {**line, "t": max(self.at, line_time(line) or 0.0)}
        event.pop("void", None)
        if line["type"] in _TIMED and (void := self._void(event)):
            event["void"] = void
        if line["type"] == "start":
            event["carry_in"] = 0.0  # the PC pays part minutes (leftover)
        elif line["type"] == "resume":
            event["pending_at"] = self.pending
        return {**event, "phone": self.dev, "phone_n": n}


def _mono(event: dict[str, Any]) -> tuple[str, float] | None:
    """``event``'s boot id and monotonic seconds; ``None``: it lacks one."""
    boot, mono = event.get("boot"), event.get("mono")
    if not isinstance(boot, str) or not boot or not isinstance(mono, int | float):
        return None
    return (boot, float(mono)) if math.isfinite(mono) else None


def line_time(line: object) -> float | None:
    """When ``line`` happened (unix s), or ``None`` when it does not say."""
    if not isinstance(line, dict):
        return None
    try:
        t = resume.event_time(line)
    except (KeyError, TypeError, ValueError) as err:
        _logger.warning("a phone line without a time: %r", err)
        return None
    return t if math.isfinite(t) and t > 0 else None


def _refused_path(sessions_dir: Path, sid: str, dev: str) -> Path:
    return sessions_dir.parent / REFUSED / f"{sid}.{dev}.jsonl"


def _read(path: Path) -> list[dict[str, Any]]:
    return resume.read_events(path) if path.is_file() else []


def _append(path: Path, events: Iterable[dict[str, Any]]) -> None:
    """Append ``events`` in one write, on a fresh line, and flush to the disk."""
    path.parent.mkdir(parents=True, exist_ok=True)
    text = "".join(json.dumps(e, ensure_ascii=False) + "\n" for e in events)
    with path.open("ab+", buffering=0) as handle:
        if handle.tell() and os.pread(handle.fileno(), 1, handle.tell() - 1) != b"\n":
            text = "\n" + text  # a line cut short by a crash
        handle.write(text.encode())
        os.fsync(handle.fileno())


def _unpaid_note(line: object) -> bool:
    """Whether ``line`` is the phone's own word that it could not pay a minute.

    Every honest session of a minute has one (the phone has no ledger key). It
    is kept aside for its number, but nothing of the lesson is lost with it.
    """
    return (
        isinstance(line, dict)
        and line.get("type") == "credit"
        and line.get("recorded") is False
    )


def refused_count(sessions_dir: Path, sid: str, dev: str) -> int:
    """How many of ``dev``'s lines of ``sid`` were refused."""
    rows = _read(_refused_path(sessions_dir, sid, dev))
    return sum(not _unpaid_note(row.get("line")) for row in rows)


def judged(
    sessions_dir: Path, sid: str, events: list[dict[str, Any]], now: float
) -> dict[str, Any] | None:
    """The ``phone_busy`` event that ``events`` of ``sid`` lack (``None``: none).

    Every other session whose file changed since this one began counts, the
    phone's too: whichever is judged later gives way.
    """
    mark = phone_mark(events)
    first = min((resume.event_time(e) for e in events if "phone_n" in e), default=now)
    if mark is None:
        return None
    spans, settled = list(mark.busy), None
    for path in sorted(sessions_dir.glob("*.jsonl")):
        if (
            path.stem == sid
            or not history.SESSION_ID.fullmatch(path.stem)
            or path.stat().st_mtime < min(first, now - _REACH)
            or (state := resume.replay(path)) is None
        ):
            continue
        conv = state.conversation
        spans += [
            (max(first, a), min(mark.last_t, b))
            for a, b in conv.clock.counted
            if a < mark.last_t and b > first
        ]
        window = conv.clock.open_window(pending=state.pending_at is not None)
        if conv.stopped or window is None or now > window[1] + SEND_GRACE:
            continue
        if window[0] < mark.last_t:
            settled = min(window[0], mark.last_t if settled is None else settled)
    if joined(spans) == joined(mark.busy) and settled == mark.settled:
        return None
    return {
        "type": BUSY,
        "t": now,
        "phone": mark.dev,
        "spans": [list(s) for s in joined(spans)],
        "settled": settled,
    }


def _set_aside(sid: str, dev: str, aside: Path, refused: list[dict[str, Any]]) -> None:
    """Keep ``refused`` in ``aside``; say once per session that turns are missing."""
    if lost := [r for r in refused if not _unpaid_note(r["line"])]:
        _logger.warning(
            "phone session %s: %d lines kept aside in %s (%s)",
            *(sid, len(lost), aside, lost[0]["why"]),
        )
    _append(aside, refused)
    why = next(
        (
            r["why"]
            for r in refused
            if isinstance(r["line"], dict) and r["line"].get("type") in _TIMED
        ),
        None,
    )
    key = f"{sid}.{dev}"
    if why is None or any(e.get("phone_session") == key for e in feedback.load()):
        return
    feedback.record(
        {
            "category": "other",
            "text": (
                f"Turns of the phone session {sid} were not taken in ({why}), "
                f"so they are not paid. They are in {aside}."
            ),
            "phone_session": key,
        }
    )


def take(
    sessions_dir: Path, sid: str, dev: str, lines: Mapping[int, Any], now: float
) -> int:
    """Take in ``dev``'s ``lines`` (by number) of ``sid``; how many the PC now has.

    Stops at a missing number and at a line dated after ``now``; both come later.
    """
    path = sessions_dir / f"{sid}.jsonl"
    aside = _refused_path(sessions_dir, sid, dev)
    old = _read(path)
    mark = phone_mark(old)
    cleaner = _Cleaner(dev)
    if old and (mark is None or mark.dev != dev):
        cleaner.foreign = "the id is another device's session"
    elif mark is not None and mark.own:
        cleaner.foreign = "the PC went on with it"
    have = {int(e["phone_n"]) for e in [*old, *_read(aside)] if "phone_n" in e}
    for event in old:
        cleaner.seen(event)
    fresh, refused, n = [], [], 1
    while n in have or n in lines:
        if n not in have:
            line = lines[n]
            if (line_time(line) or 0.0) > now:
                break
            if why := cleaner.refusal(line):
                refused.append({"phone_n": n, "why": why, "line": line})
            else:
                fresh.append(cleaner.clean(line, n))
                cleaner.seen(fresh[-1])
        n += 1
    if refused:
        _set_aside(sid, dev, aside, refused)
    if fresh:
        busy = judged(sessions_dir, sid, [*old, *fresh], now)
        _append(path, [*([busy] if busy else []), *fresh])
    return n - 1


def rejudge(sessions_dir: Path, sid: str, now: float) -> PhoneMark | None:
    """Judge a held session again; its mark afterwards (``None``: not a phone's)."""
    path = sessions_dir / f"{sid}.jsonl"
    events = _read(path)
    mark = phone_mark(events)
    if mark is None or mark.settled is None:
        return mark
    if busy := judged(sessions_dir, sid, events, now):
        _append(path, [busy])
        return phone_mark([*events, busy])
    return mark


def settle(
    sessions_dir: Path, sid: str, dev: str, now: float, pay: Callable[[str], bool]
) -> None:
    """Judge ``sid`` again if it is held, pay it, and note whether more is due.

    The index has the session before anything is paid: the leftover sum asks it
    for the phone's newest one. A session the PC may go on with stays due for
    its day, since minutes freed later are not on the live clock.
    """
    if not (sessions_dir / f"{sid}.jsonl").is_file():
        return  # no line of it may count
    phone_index.write(sessions_dir, sid, dev, due=True)
    mark = rejudge(sessions_dir, sid, now)
    paid = pay(sid)
    held = mark is not None and mark.settled is not None
    today = sid[:8] == time.strftime("%Y%m%d", time.localtime(now))
    going = mark is not None and mark.handed and not mark.over and today
    phone_index.write(sessions_dir, sid, dev, due=held or going or not paid)
