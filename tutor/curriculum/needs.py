# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Modules that wait for another subject: ``Module.needs`` and ``waiting``.

``requires`` names modules of the same plan. ``needs`` names what another
subject must teach first: ``"lean-4/tactics"`` (that module mastered) or
``"lean-4"`` (the whole subject: approved and every module mastered). A
subject that is gone (archived, removed) or a module that is gone (a
redraft renamed it) never holds anything: a learner is never stuck on what
he cannot reach.

A plan only sees itself (``rules.View``), so :func:`refresh` writes each
module's unmet needs to ``Module.waiting`` from every subject's plan;
``rules.unlocked`` reads it. ``advance.fold_and_advance`` calls it before
and after its pass, so a mastery opens the modules that need it in the
same sync.

:func:`elsewhere` sends a start on to the subject it waits for: when a
subject has nothing to teach or review now and one of its modules waits,
``session_start`` opens a session there instead (kuhy, 2026-12-13: the
blocker first, then back).
"""

from __future__ import annotations

from typing import TYPE_CHECKING

from tutor.curriculum.errors import BAD_REQUEST, NO_CARD_LEFT, RequestError
from tutor.curriculum.records import ref_list
from tutor.curriculum.subject_store import LOCK, Change

if TYPE_CHECKING:
    from tutor.curriculum.context import Context
    from tutor.curriculum.records import Plan


def split(ref: str) -> tuple[str, str]:
    """``"subject/module"`` -> (subject, module); ``"subject"`` -> (subject, "")."""
    subject, _, module = ref.partition("/")
    return subject, module


def _met(plans: dict[str, Plan], ref: str) -> bool:
    subject, module = split(ref)
    plan = plans.get(subject)
    if plan is None:
        return True  # gone: holds nothing
    if not module:
        done = all(m.status == "mastered" for m in plan.modules)
        return plan.status == "approved" and done
    found = plan.module(module)
    return found is None or found.status == "mastered"


def refresh(ctx: Context) -> list[str]:
    """Write every module's ``waiting``; returns the subjects that changed."""
    changed = []
    with LOCK:
        names = ctx.subjects.subjects()
        plans = {s: p for s in names if (p := ctx.subjects.plan(s)) is not None}
        for subject, plan in plans.items():
            moved = False
            for module in plan.modules:
                waiting = [r for r in module.needs if not _met(plans, r)]
                if waiting != module.waiting:
                    module.waiting, moved = waiting, True
            if moved:
                meta = ctx.subjects.need_meta(subject)
                ctx.subjects.commit(subject, meta, Change(plan=plan))
                changed.append(subject)
    return changed


def add(ctx: Context, subject: str, module: str, ref: str) -> None:
    """``subject``'s ``module`` needs ``ref`` from now on (then a refresh)."""
    with LOCK:
        meta = ctx.subjects.need_meta(subject)
        plan = ctx.subjects.plan(subject)
        found = plan.module(module) if plan is not None else None
        if plan is None or found is None:
            msg = f"{subject} has no module {module}"
            raise RequestError(BAD_REQUEST, msg)
        if ref not in found.needs:
            found.needs = [*found.needs, *ref_list([ref], "needs")]
            ctx.subjects.commit(subject, meta, Change(plan=plan))
    refresh(ctx)


def elsewhere(ctx: Context, err: RequestError) -> tuple[str, str] | None:
    """The subject a refused start should teach instead, and why; else None.

    Only for ``no_card_left`` with no card to review now and nothing being
    written: the subject's first module that waits (plan order) names it.
    A subject that is gone, archived or the same one never takes the start.
    """
    subject = err.extra.get("subject_id")
    if err.code != NO_CARD_LEFT or not isinstance(subject, str):
        return None
    if err.extra.get("gate_cards") or err.extra.get("writing"):
        return None
    plan = ctx.subjects.plan(subject)
    refs = [r for m in plan.modules for r in m.waiting] if plan else []
    there = split(refs[0])[0] if refs else ""
    meta = ctx.subjects.meta(there) if there and there != subject else None
    if meta is None or there in ctx.archived():
        return None
    here = ctx.subjects.meta(subject)
    name = here.title if here and here.title else subject
    why = f"{name} waits for {meta.title or there} first: this card is from it."
    return there, why
