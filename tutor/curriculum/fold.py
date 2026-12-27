# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The event-log fold: a pure function of the events, the same in Dart.

``DOCS-contract-curriculum.md`` §4/§5, step by step:

1. merge every device's events and sort them by ``(at, eid)``;
2. drop a ``review`` that comes less than 60 s after an earlier *kept*
   review of the same card from a *different* device (an offline double tap
   on two phones); the same device rating twice is kept;
3. per card: ``taught`` starts a NEW FSRS card reviewed Good at ``at``
   (re-teaching resets it), ``untaught`` takes the card out of the queue, a
   ``review`` on an untaught card is ignored;
4. a review applies whatever its ``rev`` (knowledge, not wording);
5. ``flag`` events are remembered by ``rev``; a card is flagged while one
   matches its current rev, so an edit (rev + 1) clears its flags;
6. a drill review (``src: "drill"``, or any review by a device that wrote a
   ``taught``/``untaught``: the worker, whose only reviews are drill picks)
   schedules like any other but never sets ``app_good`` (§6 ``reviewed``);
7. a ``review`` whose eid some ``review_undo`` names in ``of`` (found over
   the whole log, so order cannot matter) is skipped before step 2: no FSRS,
   no dedupe, no ``app_good``, not ``kept`` (listed in ``undone``). An undo
   naming an unknown or non-review eid does nothing;
8. ``cap_lift`` and ``new_cap`` (the old daily cap, gone) are kept, unused;
9. ``struggle(rev)`` (``DOCS-contract-struggle.md`` §3): the trailing run of
   Again among the kept reviews since taught at the card's current ``rev``;
10. ``subject_archive``/``subject_unarchive`` change no card here (the app
   skips them too): the PC masks archived subjects afterwards (:func:`without`);
11. ``unchecked`` on a taught card marks it taught without Claude; ``checked``,
   ``taught`` (re-teaching) and ``untaught`` clear the mark. A ``taught`` with
  ``phone`` (by the phone alone) sets it, and no guard counts that card until
  an event without ``phone`` checks or re-teaches it. An ``unchecked``
   on an untaught card does nothing.

``contract/fsrs_vectors.json`` (``fsrs_vectors.py``) pins the results.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import UTC, datetime, timedelta
from typing import TYPE_CHECKING, Any, Final

import fsrs

from tutor.curriculum.eventlog import (
    CHECKED,
    DRILL,
    GLOBAL_KINDS,
    REVIEW_UNDO,
    SUBJECT_KINDS,
    UNCHECKED,
)

if TYPE_CHECKING:
    from collections.abc import Iterable

DEDUPE_MS: Final = 60_000
WORKER_KINDS: Final = frozenset({"taught", "untaught"})
EPOCH: Final = datetime(1970, 1, 1, tzinfo=UTC)
_MS: Final = timedelta(milliseconds=1)
SCHEDULER: Final = fsrs.Scheduler(
    desired_retention=0.9,
    learning_steps=(),
    relearning_steps=(),
    maximum_interval=36500,
    enable_fuzzing=False,
)
Ref = tuple[str, str]  # (subject, card)


def to_dt(ms: int) -> datetime:
    """Unix ms -> aware UTC datetime, exactly (no float rounding)."""
    return EPOCH + timedelta(milliseconds=ms)


def to_ms(when: datetime) -> int:
    """Aware datetime -> unix ms."""
    return (when - EPOCH) // _MS


@dataclass
class CardFold:
    """One card's folded history."""

    taught_at: int | None = None  # the last ``taught``; None while untaught
    session: str = ""
    memory: fsrs.Card | None = None
    reviews: list[tuple[int, int]] = field(default_factory=list)  # since taught
    revs: list[int] = field(default_factory=list)  # each review's ``rev``
    flag_revs: set[int] = field(default_factory=set)
    new_at: list[int] = field(default_factory=list)  # taught while untaught
    app_good: bool = False  # a non-drill review >= Good since taught
    unchecked: bool = False  # taught without Claude, not checked yet (step 11)
    phone: bool = False  # taught by the phone alone, not checked on the PC

    @property
    def taught(self) -> bool:
        """Whether the card is taught (in the review queue)."""
        return self.taught_at is not None

    def flagged(self, rev: int) -> bool:
        """Whether a flag matches the card's current ``rev``."""
        return rev in self.flag_revs

    def struggle(self, rev: int) -> int:
        """Again ratings in a row at ``rev``, newest back; a Hard+ at it ends them."""
        run = 0
        for at_rev, (_, rating) in zip(
            reversed(self.revs), reversed(self.reviews), strict=True
        ):
            if at_rev != rev:
                continue  # rated another wording: neither counts nor ends the run
            if rating != fsrs.Rating.Again:
                break
            run += 1
        return run

    def fsrs_state(self) -> dict[str, Any] | None:
        """``{"due","stability","difficulty","state"}`` or None if untaught."""
        if self.memory is None:
            return None
        return {
            "due": to_ms(self.memory.due),
            "stability": self.memory.stability,
            "difficulty": self.memory.difficulty,
            "state": self.memory.state.name.lower(),
        }


@dataclass
class Fold:
    """The fold of the whole log: per-card state plus what was kept."""

    cards: dict[Ref, CardFold] = field(default_factory=dict)
    kept: list[dict[str, Any]] = field(default_factory=list)
    dropped: list[str] = field(default_factory=list)  # cross-device duplicates
    ignored: list[str] = field(default_factory=list)  # reviews of untaught cards
    undone: list[str] = field(default_factory=list)  # reviews a review_undo names

    def card(self, subject: str, card: str) -> CardFold:
        """The card's fold (an empty, untaught one if it never appeared)."""
        return self.cards.get((subject, card)) or CardFold()

    def taught_ids(self, subject: str) -> set[str]:
        """Ids of the subject's taught cards."""
        return {c for (s, c), f in self.cards.items() if s == subject and f.taught}

    def pc_taught_ids(self, subject: str) -> set[str]:
        """Taught cards a guard may count: not taught by the phone alone."""
        return {c for c in self.taught_ids(subject) if not self.cards[subject, c].phone}


def _review(
    state: CardFold, at: int, rating: int, *, drill: bool = False, rev: int = 1
) -> None:
    # None only right after ``_teach`` cleared it: a new card, due at once.
    memory = state.memory or fsrs.Card(card_id=1, due=to_dt(at))
    state.memory, _ = SCHEDULER.review_card(memory, fsrs.Rating(rating), to_dt(at))
    state.reviews.append((at, rating))
    state.revs.append(rev)
    state.app_good = state.app_good or (not drill and rating >= fsrs.Rating.Good)


def workers(events: Iterable[dict[str, Any]]) -> set[str]:
    """Devices that wrote a ``taught``/``untaught``: the PC worker(s)."""
    return {e["dev"] for e in events if e["k"] in WORKER_KINDS}


def is_drill(event: dict[str, Any], worker_devs: set[str]) -> bool:
    """A drill pick: tagged ``src: drill``, or (older picks) by a worker."""
    return event.get("src") == DRILL or event["dev"] in worker_devs


def _teach(state: CardFold, event: dict[str, Any]) -> None:
    at = int(event["at"])
    # A phone re-teaching what the PC taught takes nothing back.
    phone = bool(event.get("phone")) and (state.taught_at is None or state.phone)
    if state.taught_at is None:
        state.new_at.append(at)
    state.taught_at, state.session = at, str(event.get("session", ""))
    state.memory, state.reviews = None, []
    _review(state, at, int(fsrs.Rating.Good))
    state.reviews, state.revs = [], []  # Good-at-taught is no recall
    state.app_good = False
    state.phone = state.unchecked = phone  # the PC still has to check it


def _duplicate(recent: list[dict[str, Any]], event: dict[str, Any]) -> bool:
    """A review < 60 s after a kept review of the card from another device."""
    return any(
        k["dev"] != event["dev"] and event["at"] - k["at"] < DEDUPE_MS for k in recent
    )


def undone_eids(events: Iterable[dict[str, Any]]) -> set[str]:
    """Eids named by a ``review_undo`` ``of`` (any device, any time)."""
    return {str(e["of"]) for e in events if e["k"] == REVIEW_UNDO}


def fold(events: Iterable[dict[str, Any]]) -> Fold:
    """Fold clean events (``eventlog.parse`` output) into per-card state."""
    out = Fold()
    recent: dict[Ref, list[dict[str, Any]]] = {}
    events = list(events)
    worker_devs = workers(events)  # the whole log first: order cannot matter
    undone = undone_eids(events)
    for event in sorted(events, key=lambda e: (e["at"], e["eid"])):
        kind = event["k"]
        # Undo: ``undone`` above; the old daily cap's events change nothing.
        if kind == REVIEW_UNDO or kind in SUBJECT_KINDS or kind in GLOBAL_KINDS:
            out.kept.append(event)
            continue
        if kind == "review" and event["eid"] in undone:
            out.undone.append(event["eid"])  # never happened: no FSRS, no dedupe
            continue
        ref: Ref = (event["s"], event["c"])
        state = out.cards.setdefault(ref, CardFold())
        if kind == "review":
            if not state.taught:
                out.ignored.append(event["eid"])
                continue
            if _duplicate(recent.get(ref, []), event):
                out.dropped.append(event["eid"])
                continue
            recent[ref] = [
                *(k for k in recent.get(ref, []) if event["at"] - k["at"] < DEDUPE_MS),
                event,
            ]
            drill, rev = is_drill(event, worker_devs), int(event.get("rev", 1))
            _review(state, event["at"], event["r"], drill=drill, rev=rev)
        elif kind == "taught":
            _teach(state, event)
        elif kind == "untaught":
            state.taught_at, state.memory, state.reviews = None, None, []
            state.revs, state.app_good, state.unchecked = [], False, False
            state.phone = False
        elif kind in (UNCHECKED, CHECKED):
            if not event.get("phone"):  # the phone's check verifies nothing
                state.unchecked = kind == UNCHECKED and state.taught
                state.phone = state.phone and state.unchecked
        else:
            state.flag_revs.add(int(event["rev"]))
        out.kept.append(event)
    return out


def without(folded: Fold, subjects: set[str]) -> Fold:
    """``folded`` minus ``subjects``' cards and events: nothing there is learned."""
    folded.cards = {r: s for r, s in folded.cards.items() if r[0] not in subjects}
    folded.kept = [e for e in folded.kept if e.get("s") not in subjects]
    return folded
