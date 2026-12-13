# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Where the engine's cards come from: a curriculum subject or the old deck.

:class:`SubjectSource` serves a migrated / generated subject: the next card is
the curriculum pick (``pick.pick``: unlocked + ready modules, card gating,
the daily new-card cap, ``cap``), ``card_done`` appends a ``taught`` event, and
concepts go to the subject's ``concepts.json``. :class:`DeckSource` is the
pre-curriculum behaviour (``deck/*.json`` + ``progress.json``), used while a
data dir has not been migrated. Both keep ``progress.json`` ``cards_done`` in
step, so the history and progress views read the same done-set.
"""

from __future__ import annotations

from dataclasses import replace
import json
from typing import TYPE_CHECKING, Any, Protocol

from tutor.curriculum import card_rules, paths, profiles, retained, rules, theory_phase
from tutor.curriculum import pick as picking
from tutor.curriculum.check_marks import first_unchecked
from tutor.curriculum.deck_source import DEFAULT_SUBJECT, DeckSource
from tutor.curriculum.errors import BAD_REQUEST, LOCKED, RequestError
from tutor.curriculum.eventlog import worker_event
from tutor.curriculum.no_card import no_card_left
from tutor.curriculum.subject_store import LOCK, Change

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.cards import Card
    from tutor.curriculum.context import Context
    from tutor.curriculum.profiles import Profile
    from tutor.store import Store


class CardSource(Protocol):
    """What the engine needs from a subject."""

    subject: str
    profile: Profile

    def cards(self) -> list[Card]:
        """Every card that can be taught or listed."""

    def done(self) -> dict[str, dict[str, Any]]:
        """Taught card id -> ``{"session": sid}`` (at least)."""

    def waived(self) -> frozenset[str]:
        """Card ids whose module C3 refuses now: they hold no card shut."""

    def pick(self, card_id: str | None, skip: str = "", opened: str = "") -> Card:
        """The card a session opens (raises ``ValueError`` / ``RequestError``).

        ``opened``: the live session's module, which counts as started.
        """

    def mark(self, card_id: str, session: str, *, done: bool) -> None:
        """Record a card taught (``done``) or taken back."""

    def mastered(self) -> list[str]:
        """Mastered concept names, oldest first."""

    def path(self, card_id: str) -> dict[str, Any] | None:
        """The card's fresh interrogation path (``paths``), if it has one."""

    def master(self, names: list[str], card_id: str, session: str) -> list[str]:
        """Record concepts; returns the new ones."""


class SubjectSource:
    """One curriculum subject of the data dir."""

    def __init__(self, store: Store, ctx: Context, subject: str) -> None:
        """``ctx.clock`` must be the engine's clock (ms)."""
        self.store, self.ctx, self.subject = store, ctx, subject
        raw = ctx.subjects.profile_raw(subject)
        self.profile = (
            profiles.Profile.from_json(raw) if raw else profiles.generated(subject, {})
        )
        plan = ctx.subjects.plan(subject) if raw else None
        if raw and plan is not None:  # a module_style rides the topic's title
            titles = {m.id: m.title for m in plan.modules}
            self.profile = self.profile.with_topics(raw, titles)

    def _view(self, *, gated: bool = False, only: str = "") -> rules.View:
        """``gated``: with the modules C3 refuses now; ``only``: ``View.only``."""
        plan = self.ctx.subjects.plan(self.subject)
        if plan is None:
            msg = f"{self.subject} has no plan yet"
            raise RequestError(BAD_REQUEST, msg)
        meta = self.ctx.subjects.meta(self.subject)
        cards = self.ctx.subjects.cards(self.subject)
        ids = [m.id for m in plan.modules] if gated else []
        held = theory_phase.refused(self.subject, ids)
        title = meta.title if meta else ""
        return rules.View(self.subject, plan, cards, title, held, only)

    def cards(self) -> list[Card]:
        """Every non-suspended card of a module that has cards, in order."""
        view = self._view()
        return [
            card_rules.as_card(cid, rec, module, fit=False)  # stored: read as is
            for module in view.plan.modules
            for cid, rec in view.module_cards(module.id)
            if not rec.suspended
        ]

    def done(self) -> dict[str, dict[str, Any]]:
        """The fold's taught cards."""
        folded = self.ctx.fold()
        return {
            cid: {"session": folded.card(self.subject, cid).session}
            for cid in folded.taught_ids(self.subject)
        }

    def waived(self) -> frozenset[str]:
        """``View.waived`` under C3 (empty for an ungated subject)."""
        return self._view(gated=True).waived

    def view(self) -> rules.View:
        """The subject's view, with the modules C3 refuses now (read mode)."""
        return self._view(gated=True)

    def pick(
        self, card_id: str | None, skip: str = "", module: str = "", opened: str = ""
    ) -> Card:
        """``pick.pick`` over the subject (``skip`` left out; ``module``: only it).

        ``opened``: the live session's module, which counts as started
        (``DOCS-contract-deck-edits.md`` §2).

        An archived subject (``archive.py``) has nothing to teach. With no
        ``card_id``, an unchecked card (``check_marks``) comes first. Any
        subject's due card holds every new one (``retained``).
        """
        view = self._view(gated=True, only=module)
        fold, now = self.ctx.fold(), self.ctx.clock()
        if self.subject in self.ctx.archived():
            err = no_card_left(
                view.title, module=None, due_at=None, writing=False, now_ms=now
            )
            err.extra |= {"subject_id": self.subject, "due_in_subject": 0}
            raise err
        # A card read without Claude is checked before any new card (spec Q10).
        card_id = card_id or first_unchecked(view, fold, skip)
        view = replace(view, retained=retained.hold(self.ctx, fold, now, self.subject))
        chosen = (
            picking.explicit(view, fold, card_id, now, opened)[0]
            if card_id
            else picking.pick(view, fold, None, now, skip)
        )
        return next(c for c in self.cards() if c.id == chosen)

    def hold_new(self, card_id: str) -> None:
        """Refuse ``card_id`` if untaught while any subject's card is due.

        The pick's own refusal (``locked`` + ``gate_cards``): the retained gate
        on a path that never picks (a resumed session, ``phase_gate``).
        """
        fold = self.ctx.fold()
        if card_id in fold.taught_ids(self.subject):
            return
        if retained.hold(self.ctx, fold, self.ctx.clock(), self.subject).held:
            self.pick(card_id)  # an untaught card while held: always raises

    def mark(self, card_id: str, session: str, *, done: bool) -> None:
        """A ``taught`` / ``untaught`` event, mirrored into ``progress.json``.

        Never a FIRST ``taught`` in a ``locked`` module (pre-generated cards):
        one taught card would open the module before its requires are
        mastered; nor in one C3 refuses now (``theory_phase``). A card taught
        before is taught again freely (re-teach, struggle help): it opens
        nothing new.
        """
        if done and card_id not in self.ctx.fold().taught_ids(self.subject):
            self._refuse_locked_module(card_id)
        kind = "taught" if done else "untaught"
        ref = (self.subject, card_id)
        at = self.ctx.clock()
        self.ctx.log.append(
            [worker_event(kind, ref, dev=self.ctx.device, at=at, session=session)]
        )
        if done:
            self.store.finish_card(card_id, session)
        else:
            self.store.unfinish_card(card_id)

    def _refuse_locked_module(self, card_id: str) -> None:
        view = self._view()
        card = view.cards.get(card_id)
        module = view.plan.module(card.module) if card else None
        held = theory_phase.refused(self.subject, [module.id] if module else [])
        if module is not None and (module.status == "locked" or module.id in held):
            msg = f"{card_id} is locked: module {module.id} is not unlocked yet"
            raise RequestError(LOCKED, msg)

    def path(self, card_id: str) -> dict[str, Any] | None:
        """``paths.fresh``: only one written for the card's current rev."""
        return paths.fresh(self.ctx, self.subject, card_id)

    def mastered(self) -> list[str]:
        """The subject's ``concepts.json`` names."""
        return [str(c.get("name")) for c in self.ctx.subjects.concepts(self.subject)]

    def master(self, names: list[str], card_id: str, session: str) -> list[str]:
        """Append the new names to ``concepts.json``."""
        with LOCK:
            meta = self.ctx.subjects.need_meta(self.subject)
            concepts = self.ctx.subjects.concepts(self.subject)
            have = {c.get("name") for c in concepts}
            fresh = list(dict.fromkeys(n for n in names if n not in have))
            at = self.ctx.clock()
            if fresh:
                added = [
                    {"name": n, "at": at, "card": card_id, "session": session}
                    for n in fresh
                ]
                self.ctx.subjects.commit(
                    self.subject, meta, Change(concepts=[*concepts, *added])
                )
        return fresh


def source_for(store: Store, ctx: Context, subject: str | None = None) -> CardSource:
    """The subject's source; the old deck while ``automation`` is unmigrated."""
    name = subject or DEFAULT_SUBJECT
    if ctx.subjects.meta(name) is not None:
        return SubjectSource(store, ctx, name)
    if name == DEFAULT_SUBJECT:
        return DeckSource(store)
    msg = f"unknown subject {name!r}"
    raise RequestError(BAD_REQUEST, msg)


def transcript_start(path: Path) -> dict[str, Any]:
    """A transcript's ``start`` event (``{}``: it has none)."""
    with path.open(encoding="utf-8") as handle:
        for line in handle:
            event = json.loads(line) if line.strip() else {}
            if isinstance(event, dict) and event.get("type") == "start":
                return event
    return {}


def transcript_subject(path: Path) -> str | None:
    """The ``subject`` of a transcript's ``start`` event (None: pre-curriculum)."""
    found = transcript_start(path).get("subject")
    return found if isinstance(found, str) else None
