# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The deterministic engagement clock: how much of a session was real study.

Pass/fail is code, never a model's opinion. The only model inputs are the
per-reply ``low_effort`` flag and each comprehension check's pass/fail; the
rest is arithmetic over event times, so "did those minutes count?" has one
answer that the learner can watch accrue instead of discovering afterwards.

Time accrues in two kinds of gap:

* **Learner gap** -- tutor message to the learner's reply. Counts in full if
  the reply arrives within :data:`REPLY_TIMEOUT` and is not low effort
  (tutor-flagged or deterministic filler); otherwise the gap earns nothing.
  It is measured from the *latest* tutor message; a reply with no unanswered
  tutor message before it earns nothing. A server restart while an on-time
  reply was waiting on the tutor restarts the window (the outage was not the
  learner's), up to :data:`OUTAGE_CAP`; a restart while the learner was idle
  excuses nothing (2026-10-20: a deploy at card end minted 47 idle minutes).
* **Tutor gap** -- a credited reply to the next tutor message, capped at
  :data:`GENERATION_CAP` so a hung model cannot farm time. A reply that earned
  nothing earns no tutor gap either ("ok" -> tutor -> "ok" accrues zero).

Gaps that would be negative (the wall clock stepped back) earn zero.

Credit is per active minute: each :data:`UNIT_SECONDS` of active time releases
one :class:`BlockReady` (a "unit"), up to :data:`MAX_UNITS` per session, and
nothing else gates it (kuhy, 2026-10-10: 21 active minutes credited nothing
because no check had passed). Checks are still tallied and reported on each
unit (cumulative over the session) so adjudication can see a minute credited
with none. The daily cap across sessions is the ledger's, not the clock's.
``carry_in`` (:mod:`tutor.leftover`) counts toward units, not active. Time in
``busy`` (another session already counted it, :mod:`tutor.phone_credit`) earns
nothing here. Pure.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import TYPE_CHECKING, Final

from tutor.clock_events import (
    ACTIVITY_MAX_AGE,
    SEND_GRACE,
    BlockReady,
    activity_time,
    reply_time,
)
from tutor.filler import is_filler

if TYPE_CHECKING:
    from collections.abc import Iterable

# Re-exported from :mod:`tutor.clock_events`: callers import them from here.
__all__ = [
    "ACTIVITY_MAX_AGE",
    "GENERATION_CAP",
    "LOW_EFFORT",
    "MAX_UNITS",
    "OUTAGE_CAP",
    "REPLY_TIMEOUT",
    "SEND_GRACE",
    "STALLED",
    "TUTOR_OVERDUE",
    "UNIT_SECONDS",
    "BlockReady",
    "EngagementClock",
    "activity_time",
    "reply_time",
]

# Long enough to think a design question through (kuhy, 2026-10-10: 3 min
# cut off real thinking; 2026-10-11: 6 min cut off a long answer).
REPLY_TIMEOUT: Final = 600.0
OUTAGE_CAP: Final = 3600.0  # a gap restarts excuse never earns more than this
GENERATION_CAP: Final = 60.0
UNIT_SECONDS: Final = 60.0  # one credited unit = one active minute
MAX_UNITS: Final = 60  # per session; the daily cap is the ledger's

STALLED: Final = f"no reply for {REPLY_TIMEOUT // 60:.0f} min"
LOW_EFFORT: Final = "low-effort reply"
TUTOR_OVERDUE: Final = "tutor not responding"


def joined(spans: Iterable[tuple[float, float]]) -> list[tuple[float, float]]:
    """``spans`` as a sorted list in which no two overlap; empty ones dropped."""
    out: list[tuple[float, float]] = []
    for start, end in sorted(s for s in spans if s[1] > s[0]):
        if out and start <= out[-1][1]:
            out[-1] = (out[-1][0], max(out[-1][1], end))
        else:
            out.append((start, end))
    return out


@dataclass(slots=True)
class _Turn:
    """Where the conversation stands: what is awaiting an answer."""

    tutor_at: float | None = None  # unanswered tutor message
    restarted_at: float | None = None  # last excused server restart
    reply_at: float | None = None  # credited reply awaiting the tutor
    check_open: bool = False


@dataclass(slots=True)
class _Tally:
    """Checks resolved so far this session (cumulative, never reset)."""

    passed: int = 0
    total: int = 0


class EngagementClock:
    """Accrues active seconds from chat events and releases a unit per minute."""

    def __init__(
        self,
        now: float,
        *,
        carry_in: float = 0.0,
        busy: Iterable[tuple[float, float]] = (),
    ) -> None:
        """Start at unix time ``now`` (earns nothing), ``carry_in`` s toward unit 1.

        ``busy``: ``(from, to)`` times that another session already counted.
        """
        del now
        self._busy = joined(busy)
        self._counted: list[tuple[float, float]] = []
        self._carry_in = carry_in
        self._active = 0.0
        self._turn = _Turn()
        self._tally = _Tally()
        self._earned: list[BlockReady] = []
        self._released = 0
        self._paused_reason: str | None = None

    @property
    def active_seconds(self) -> float:
        """Seconds of engagement credited so far."""
        return self._active

    @property
    def carry_in(self) -> float:
        """Seconds of earlier cards that count toward the first unit."""
        return self._carry_in

    @property
    def counted(self) -> list[tuple[float, float]]:
        """The ``(from, to)`` times that earned (without ``busy``), joined."""
        return joined(self._counted)

    def open_window(self, *, pending: bool) -> tuple[float, float] | None:
        """``(from, until)``: time a reply still to come may earn; ``None``: none.

        ``pending``: a learner message is waiting on the tutor (the clock
        hears of it only with the answer), which a restart may excuse.
        """
        opened = self._turn.tutor_at
        if opened is None:
            return None
        excused = pending or self._turn.restarted_at is not None
        return opened, opened + (OUTAGE_CAP if excused else REPLY_TIMEOUT)

    def tutor_message(self, t: float) -> None:
        """The tutor finished a message at ``t`` (call once it is fully shown)."""
        if (since := self._turn.reply_at) is not None:
            self._accrue(min(t - since, GENERATION_CAP), since, t)
            self._turn.reply_at = None
        self._turn.tutor_at, self._turn.restarted_at = t, None

    def server_restarted(self, t: float, *, pending_at: float | None) -> None:
        """The server came back at ``t``; ``pending_at``: the reply in flight.

        The open reply window starts over only if a learner reply sent at
        ``pending_at`` was waiting on the tutor and was itself on time. With
        none (``None``) the restart changes nothing: idle time stays idle.
        """
        if pending_at is not None and not self._late(pending_at):
            self.excuse_restart(t)

    def excuse_restart(self, t: float) -> None:
        """Start an open reply window over at ``t``, unconditionally.

        The pre-2026-10-20 rule, kept for replaying ``resume`` events logged
        without ``pending_at``: the ledger already pays what it earned.
        """
        if self._turn.tutor_at is not None:
            self._turn.restarted_at = t

    def reopened(self, t: float) -> None:
        """A stopped session reopened at ``t``: the idle gap before earns nothing.

        Like a fresh tutor message at ``t``: the learner's next reply is timed
        from the reopening, never from the last message before the stop.
        """
        self._turn = _Turn(tutor_at=t)

    def user_reply(self, t: float, text: str, *, low_effort: bool) -> None:
        """The learner replied at ``t``; ``low_effort`` is the tutor's verdict."""
        if self._turn.tutor_at is None:
            return
        since, late = self._turn.tutor_at, self._late(t)
        self._turn.tutor_at = None
        if low_effort or is_filler(text, check_open=self._turn.check_open):
            self._paused_reason = LOW_EFFORT
            return
        # A substantive reply earns the tutor's answer time even when late.
        self._turn.reply_at = t
        if late:
            self._paused_reason = STALLED
            return
        self._paused_reason = None
        self._accrue(t - since, since, t)

    def check_posed(self, t: float) -> None:
        """The tutor posed a comprehension check at ``t``; bare yes/no now counts."""
        del t
        self._turn.check_open = True

    def check_result(self, t: float, *, passed: bool) -> None:
        """The open check resolved at ``t``; tallied for the next unit's report."""
        self._turn.check_open = False
        self._tally.total += 1
        if passed:
            self._tally.passed += 1
        self._release(t)

    def check_dropped(self) -> None:
        """The open check was abandoned (the card changed): bare yes/no is filler."""
        self._turn.check_open = False

    def ready_blocks(self) -> list[BlockReady]:
        """Units earned since the previous call; each is returned exactly once."""
        fresh = self._earned[self._released :]
        self._released = len(self._earned)
        return fresh

    def snapshot(self, now: float | None = None) -> dict[str, object]:
        """JSON-able state.

        Without ``now``, ``paused_reason`` says why the most recent gap earned
        nothing (sticky until a gap is credited). With ``now``, an open window
        is judged live: running (``None``), stalled, or tutor overdue.
        """
        reason = self._paused_reason
        turn = self._turn
        if now is not None and turn.tutor_at is not None:
            reason = STALLED if self._late(now) else None
        elif now is not None and turn.reply_at is not None:
            reason = TUTOR_OVERDUE if now - turn.reply_at > GENERATION_CAP else None
        return {
            "active_seconds": self._active,
            "blocks_earned": len(self._earned),
            "paused": reason is not None,
            "paused_reason": reason,
        }

    def _late(self, t: float) -> bool:
        """Whether ``t`` is past the open window (restarted by a server restart)."""
        opened = self._turn.tutor_at or 0.0
        since = self._turn.restarted_at or opened
        return t - since > REPLY_TIMEOUT or t - opened > OUTAGE_CAP

    def _accrue(self, seconds: float, start: float, t: float) -> None:
        """Count ``seconds`` from ``start`` (none if negative), then release units."""
        if seconds > 0.0:
            end = start + seconds
            taken = sum(
                max(0.0, min(end, to) - max(start, frm)) for frm, to in self._busy
            )
            self._active += max(0.0, seconds - taken)
            self._counted += self._free(start, end)
        self._release(t)

    def _free(self, start: float, end: float) -> list[tuple[float, float]]:
        """The parts of ``start`` to ``end`` outside ``busy``."""
        out, at = [], start
        for frm, to in self._busy:
            if to > at and frm < end:
                out.append((at, frm))
                at = to
        return [*out, (at, end)]

    def _release(self, t: float) -> None:
        """Earn every unit whose time is in (a loop: a big accrual strands none)."""
        while (
            len(self._earned) < MAX_UNITS
            and self._active + self._carry_in >= (len(self._earned) + 1) * UNIT_SECONDS
        ):
            self._earned.append(
                BlockReady(
                    block=len(self._earned) + 1,
                    active_seconds=self._active,
                    ended_at=t,
                    checks_passed=self._tally.passed,
                    checks_total=self._tally.total,
                )
            )
