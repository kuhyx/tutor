# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The model-free drill: multiple choice on taught cards, for when Claude is not.

:meth:`Drill.next` picks a card already taught (the curriculum fold's taught
set, plus ``progress.json`` ``cards_done`` for ``automation``), due first and
oldest due first, a finished subject's due card before any other (the
retained gate, ``curriculum/retained.py``), and offers its ``back`` among up
to three other backs, the closest cards first (:mod:`tutor.distractors`),
as many as fit one phone page (:mod:`tutor.drill_fit`).
:meth:`Drill.answer` grades it in code and appends one ``review`` event (Good
/ Again) to the event log in the app's shape, so the app's FSRS fold sees it
once the relay has pushed it.

Credit is the tutor's: a drill run is a session (``drill-<id>``, one per local
day), the prompt-to-answer gap accrues on an :class:`EngagementClock` like a
learner gap, right or wrong, and released minutes go through
``unit_credit.credit_units``, their rows naming the answered card's subject and
module with ``activity: "review"`` (``DOCS-contract.md`` §7, C1); the run and
its pay are :mod:`tutor.model_free_pay`'s, shared with read mode (a pick under
``MIN_PICK_SECONDS`` earns nothing). The open prompt lives in memory only:
after a restart, answering it is :class:`PromptGoneError` (``unknown_prompt``),
never a crash.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime
import logging
from typing import TYPE_CHECKING, Any, Final

from tutor import distractors, ledger_pay, unavailable
from tutor.curriculum import retained
from tutor.curriculum.deck_source import DEFAULT_SUBJECT
from tutor.curriculum.errors import RequestError
from tutor.curriculum.eventlog import DRILL, review_event
from tutor.curriculum.ids import ulid
from tutor.curriculum.source import source_for
from tutor.distractors import options_for
from tutor.ledger_twin import REVIEW
from tutor.model_free_pay import Runs, credited

if TYPE_CHECKING:
    from tutor.cards import Card
    from tutor.curriculum.context import Context
    from tutor.curriculum.fold import Fold
    from tutor.store import Store

GOOD: Final = 3
AGAIN: Final = 1
FIT_TRIES: Final = 20
"""Due cards tried for a question that fits one phone page before the first."""
_logger = logging.getLogger(__name__)


class PromptGoneError(LookupError):
    """The answered prompt is not open (answered, replaced, or lost on restart)."""

    @property
    def code(self) -> str:
        """The contract code ``relay.errors.classify`` reads."""
        return "unknown_prompt"


@dataclass(frozen=True)
class Prompt:
    """One open question: which card, its options and when it was shown."""

    prompt_id: str
    subject: str
    card: Card
    options: list[str]
    answer: int
    shown_at: float
    rev: int


@dataclass(frozen=True)
class _Taught:
    """A taught card, when it is due, and the cards distractors come from."""

    subject: str
    card: Card
    due_ms: int
    rev: int
    pool: list[Card]


def _iso_ms(value: object) -> int:
    """An ISO time (``progress.json``) in unix ms; 0 when absent or unreadable."""
    try:
        return int(datetime.fromisoformat(str(value)).timestamp() * 1000)
    except ValueError:
        _logger.warning("progress.json time %r unreadable; drilled as oldest", value)
        return 0


def _first_fitting(ordered: list[_Taught], pid: str) -> tuple[_Taught, list[str], int]:
    """The first of ``ordered`` (up to :data:`FIT_TRIES`) asked on one phone page.

    A card whose back leaves no room for even one other option on the
    phone's page (``drill_fit``) waits for the next pick; when none of the
    first few fits, the first is asked anyway and the app shrinks it.
    """
    for item in ordered[:FIT_TRIES]:
        shown, answer = options_for(item.card, item.pool, pid)
        if distractors.fits(item.card, shown):
            return item, shown, answer
    first = ordered[0]
    return (first, *options_for(first.card, first.pool, pid))


class Drill:
    """The drill of one data dir; at most one prompt is open at a time."""

    def __init__(self, store: Store, ctx: Context) -> None:
        """``ctx.device`` signs the review events (the worker's own log)."""
        self.store, self.ctx = store, ctx
        self.pending: Prompt | None = None
        self.runs = Runs(store.root, "drill")
        self._answered: dict[tuple[str, str], int] = {}

    def next(self, subject: str | None, at: float) -> dict[str, Any]:
        """The next question (it replaces any open one), or ``{"empty": True}``."""
        found = self._taught(subject)
        if not found:
            return {"empty": True}
        # A finished subject's due card first (the retained gate), then by due.
        kept, now = set(retained.subjects(self.ctx)), int(at * 1000)
        ordered = sorted(
            found,
            key=lambda t: (
                not (t.subject in kept and t.due_ms <= now),
                t.due_ms,
                t.subject,
                t.card.id,
            ),
        )
        pid = ulid(int(at * 1000))
        item, shown, answer = _first_fitting(ordered, pid)
        card = item.card
        self.pending = Prompt(pid, item.subject, card, shown, answer, at, item.rev)
        self.runs.log(
            self.runs.run_for(at), {"type": "prompt", "id": pid, "card": card.id}
        )
        window = unavailable.current(at)
        return {
            "prompt_id": pid,
            "card": {"subject": item.subject, "id": card.id, "front": card.front},
            "options": shown,
            "today": self.runs.today(at),
            "unavailable": window and {"until": window.end, "reason": window.reason},
        }

    def answer(self, prompt_id: str, choice: int, at: float) -> dict[str, Any]:
        """Grade the pick, log its review, accrue and credit the gap."""
        prompt, run = self.pending, self.runs.current
        if prompt is None or run is None or prompt.prompt_id != prompt_id:
            msg = "that drill question is no longer open; ask for the next one"
            raise PromptGoneError(msg)
        if not 0 <= choice < len(prompt.options):
            msg = f"choice {choice} is not one of the {len(prompt.options)} options"
            raise ValueError(msg)
        self.pending = None
        correct, card = choice == prompt.answer, prompt.card
        ref, span = (
            (prompt.subject, card.id),
            (int(prompt.shown_at * 1000), int(at * 1000)),
        )
        rating = GOOD if correct else AGAIN
        event = review_event(
            ref, rating, dev=self.ctx.device, span=span, rev=prompt.rev
        )
        event["src"] = DRILL  # a pick never makes a card ``reviewed`` (§6)
        self.ctx.log.append([event])
        self._answered[ref] = span[1]
        # Every minute released here ends at this answer, on this card.
        taught = ledger_pay.Taught(
            subject=prompt.subject, module=card.topic.stem, activity=REVIEW
        )
        rows = self.runs.accrue(run, (prompt.shown_at, at), taught)
        self.runs.log(run, {"type": "answer", "card": card.id, "correct": correct})
        return {
            "correct": correct,
            "answer_index": prompt.answer,
            "back": card.back,
            "excerpt": card.excerpt,
            "source": card.source,
            "minute_credited": credited(rows),
            "today": self.runs.today(at),
        }

    def _taught(self, subject: str | None) -> list[_Taught]:
        """Every taught card of ``subject`` (None: of every subject)."""
        folded = self.ctx.fold()
        names = [subject] if subject else self.ctx.subjects.subjects()
        if not subject and DEFAULT_SUBJECT not in names:
            names.append(DEFAULT_SUBJECT)  # the unmigrated deck
        return [item for name in names for item in self._of(name, folded)]

    def _of(self, name: str, folded: Fold) -> list[_Taught]:
        """``name``'s taught cards: the fold's, plus ``cards_done`` for automation."""
        src = source_for(self.store, self.ctx, name)
        try:
            pool = src.cards()
        except RequestError as err:  # a subject still drafting its plan
            _logger.warning("drill skips %s: %s", name, err.message)
            return []
        done = self.store.progress()["cards_done"]
        taught = set(src.done()) | (set(done) if name == DEFAULT_SUBJECT else set())
        records = self.ctx.subjects.cards(name)
        out: list[_Taught] = []
        for card in (c for c in pool if c.id in taught):
            state = folded.card(name, card.id).fsrs_state()
            due = state["due"] if state else _iso_ms(done.get(card.id, {}).get("at"))
            # A card with no FSRS state must still rotate once answered here.
            due = max(due, self._answered.get((name, card.id), 0))
            rec = records.get(card.id)
            out.append(_Taught(name, card, due, rec.rev if rec else 1, pool))
        return out
