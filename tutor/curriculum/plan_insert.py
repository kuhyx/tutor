# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Put a new module before another one of an approved plan (a flag's big ask).

A flag can ask for more than one card can give: a topic to learn first, such
as a Lean course before Lean proofs. ``flag_fix`` then calls
:func:`insert_before`: the new module goes right before the flagged card's
module (empty, ``locked``, no ``requires``, so the next sync unlocks it and
the worker drafts its cards from its title and summary), and the flagged
module requires it: its cards wait until the new module is mastered, unless
the learner was taught one of them already (``rules.unlocked``). No cap on
the module count applies (``plan_checks`` caps a planner's draft): small
modules of small cards are the tutor's way, never a reason to refuse. The
new module needs nothing and sits before the module that needs it, so the
plan's order rule holds. A finished subject (``completed``,
``review_only``) is ``active`` again: the learner asked for more.
"""

from __future__ import annotations

from typing import TYPE_CHECKING

from tutor.curriculum.errors import PLAN_CONFLICT, RequestError
from tutor.curriculum.ids import slug
from tutor.curriculum.records import MAX_SUMMARY, MAX_TITLE, Module
from tutor.curriculum.subject_store import LOCK, Change

if TYPE_CHECKING:
    from collections.abc import Collection

    from tutor.curriculum.context import Context


def insert_before(
    ctx: Context,
    subject: str,
    module: str,
    about: tuple[str, str],
    seen: Collection[str],
) -> str:
    """Insert module ``about`` = (title, summary) before ``module``; its id.

    ``seen``: the module ids the asker was shown. A module added since (by
    another fix) may already cover the ask: that is ``plan_conflict``, and
    the asker looks again.
    """
    title, summary = " ".join(about[0].split()), " ".join(about[1].split())
    with LOCK:
        meta = ctx.subjects.need_meta(subject)
        plan = ctx.subjects.plan(subject)
        if plan is None or plan.status != "approved":
            msg = f"{subject} has no approved plan"
            raise RequestError(PLAN_CONFLICT, msg)
        new = [m.title for m in plan.modules if m.id not in seen]
        if new:
            msg = f"the plan gained {new} meanwhile; ask again only if none covers it"
            raise RequestError(PLAN_CONFLICT, msg)
        at = [m.id for m in plan.modules].index(module)
        target = plan.modules[at]
        added = Module(
            id=slug(title, {m.id for m in plan.modules}, fallback="module"),
            title=title[:MAX_TITLE],
            summary=summary[:MAX_SUMMARY],
            depth=target.depth,
        )
        plan.modules.insert(at, added)
        if meta.status in {"completed", "review_only"}:
            meta.status = "active"  # the flag asked for more to learn
        target.requires = [*target.requires, added.id]
        plan.history.append(
            {
                "rev": plan.rev,
                "comment": f"a flag asked for {added.id} before {module}",
                "at": ctx.clock(),
            }
        )
        ctx.subjects.commit(subject, meta, Change(plan=plan))
    return added.id
