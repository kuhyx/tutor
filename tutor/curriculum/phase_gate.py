# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""C3 at the engine's doors: a live, resumed or finished card of a refused module.

``SubjectSource.pick`` and ``mark`` refuse a module ``theory_phase`` does not
list; these helpers carry the same rule to the paths that never pick: a
reply on the live card, a resume, a follow-up and the tutor's own
``card_done``. Every refusal reuses an existing state (the pick's
``no_card_left``, a resume that "cannot be continued", a refused
``card_done``). A refused ``card_done`` is shown as the model's rewrite or
the lock bubble with the module title (``tutor.done_refusal``), never as
the draft that called the card done. :func:`hold_resume` carries the
retained gate (``retained.py``) to a resume the learner asks for.

The same doors hold an untaught card whose module is shut now: locked
(``rules.unlocked``), or waiting for another subject (``Module.waiting``,
``pick``). A session opened before its module shut never goes on teaching
it; Continue picks afresh, and the pick says what to do first.
"""

from __future__ import annotations

from typing import TYPE_CHECKING

from tutor import continuing, gating, resume
from tutor.curriculum import rules, theory_phase
from tutor.curriculum.source import SubjectSource

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.cards import Card
    from tutor.curriculum.source import CardSource


def refuses(src: CardSource, card_id: str) -> bool:
    """Whether C3 or a shut module keeps the tutor from teaching ``card_id`` now.

    Only a card's first teaching is gated: a taught card (re-teach, struggle
    help, its follow-up) is always revisitable, whatever its module.
    """
    if not isinstance(src, SubjectSource):
        return False
    fold = src.ctx.fold()
    if card_id in fold.taught_ids(src.subject):
        return False
    cards = src.ctx.subjects.cards(src.subject)
    rec = cards.get(card_id)
    if rec is None:
        return False
    if src.subject in theory_phase.GATED and theory_phase.refused(
        src.subject, [rec.module]
    ):
        return True
    plan = src.ctx.subjects.plan(src.subject)
    module = plan.module(rec.module) if plan else None
    if plan is None or module is None:
        return False
    view = rules.View(src.subject, plan, cards)
    return bool(module.waiting) or not rules.unlocked(view, module, fold)


def refuse_live(src: CardSource, card_id: str) -> None:
    """Raise the pick's own refusal (``no_card_left``) for a refused live card."""
    if refuses(src, card_id):
        src.pick(card_id)  # pick.pick: a refused module's card always raises


def blockers(src: CardSource, card: Card) -> list[str]:
    """What keeps the tutor's ``card_done`` from marking ``card`` taught.

    The requires not done yet (``gating``), else the card's module when C3
    refuses it (the phase moved while the model was answering).
    """
    need = gating.missing(card, src.done(), src.waived())
    return need or ([card.topic.stem] if refuses(src, card.id) else [])


def hold_resume(src: CardSource, path: Path) -> None:
    """The retained gate on a resume: a session on an untaught card waits.

    Raises the pick's ``locked`` (+ ``gate_cards``) while a finished
    subject's card is due; a taught card (follow-up, re-teach) never waits.
    """
    state = resume.replay(path)
    if state is not None and isinstance(src, SubjectSource):
        src.hold_new(state.conversation.card_id)


def open_session(sessions_dir: Path, src: CardSource) -> Path | None:
    """``continuing.open_session``, but never one on a refused module's card."""
    found = continuing.open_session(sessions_dir, src.subject, src.done())
    state = resume.replay(found) if found else None
    if state is not None and refuses(src, state.conversation.card_id):
        return None
    return found
