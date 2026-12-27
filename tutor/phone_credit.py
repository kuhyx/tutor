# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""What a transcript taught on the phone says about its credit on the PC.

The PC (``relay.phone_intake``) writes the phone's lines into its own
``sessions/<sid>.jsonl``, each marked ``"phone": <device>, "phone_n": <line>``,
and replays them through the same clock as its own sessions. So that no minute
is paid twice, it adds a ``phone_busy`` event of its own::

    {"type": "phone_busy", "spans": [[from, to], ..], "settled": <t> | null}

A line of the phone may carry ``void``: the part of the gap before it that the
phone's monotonic clock does not show. It counts as busy too.

* ``spans``: times that another session already counted. The replay takes the
  union over all such events off the clock (:class:`tutor.clock.EngagementClock`
  ``busy``), so units, part minutes and a handover to the PC all follow.
* ``settled``: the phone's time after it is held, since another session's
  answer window is still open there: it counts as busy too until a later event
  frees it. ``null``: none is held. The last event wins.

A replay therefore only ever finds more units than the one before, so paying
its unpaid units pays each minute once, also when the PC goes on with it.

Pure: what is held or busy is decided in ``relay.phone_intake``.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import TYPE_CHECKING, Any, Final

if TYPE_CHECKING:
    from collections.abc import Iterable

BUSY: Final = "phone_busy"
HANDOVER: Final = "handover"
# Written about a session, not in it: no sign that the PC went on with it.
_NOTES: Final = frozenset({BUSY, "credit"})


@dataclass(slots=True)
class PhoneMark:
    """The phone's part of one transcript."""

    dev: str
    lines: int = 0  # the highest line number taken in
    last_t: float = 0.0  # when the last of them happened
    handed: bool = False  # the phone gave it to the PC
    own: bool = False  # the PC wrote turns of its own into it
    over: bool = False  # stopped, or its next card was chosen
    busy: list[tuple[float, float]] = field(default_factory=list)
    settled: float | None = None

    @property
    def teaching(self) -> bool:
        """Whether the phone may still send lines: the PC must not go on with it."""
        return not (self.handed or self.over or self.own)

    @property
    def blocked(self) -> list[tuple[float, float]]:
        """The times the replay must not count now: ``busy`` and what is held."""
        if self.settled is None:
            return self.busy
        return [*self.busy, (self.settled, self.last_t)]


def phone_mark(events: Iterable[dict[str, Any]]) -> PhoneMark | None:
    """The phone's part of ``events``; ``None``: a session of this PC alone."""
    mark: PhoneMark | None = None
    for event in events:
        kind = event.get("type")
        if "phone_n" in event:
            mark = mark or PhoneMark(str(event.get("phone", "")))
            mark.lines = max(mark.lines, int(event["phone_n"]))
            mark.last_t = max(mark.last_t, float(event.get("t", 0.0)))
            mark.handed |= kind == HANDOVER
            if void := event.get("void"):  # the wall clock jumped: not counted
                mark.busy.append((float(void[0]), float(void[1])))
        elif kind == BUSY:
            mark = mark or PhoneMark(str(event.get("phone", "")))
            mark.busy += [(float(a), float(b)) for a, b in event.get("spans", [])]
            mark.settled = event.get("settled")
        elif mark is not None and kind not in _NOTES:
            mark.own = True
        if mark is not None:
            mark.over = _over(event, was=mark.over)
    return mark


def _over(event: dict[str, Any], *, was: bool) -> bool:
    """Whether the session is at its end after ``event``."""
    kind = event.get("type")
    if kind == "stop" or (kind == "next_card" and not event.get("ui")):
        return True
    return was and kind != "follow_up_open"
