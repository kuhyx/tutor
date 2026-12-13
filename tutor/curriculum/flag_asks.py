# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A flag's asks that are bigger than cards: a module or a subject first.

``flag_fix`` shows the model the subject's modules and the other subjects
(:func:`parts`) and applies its ``module`` and ``subject`` answers
(:func:`apply`) before it touches any card:

- ``module``: a new module right before the flagged card's module
  (``plan_insert``);
- ``subject``: the flagged card's module ``needs`` another subject first
  (``needs``): one that exists (``id``: ``subject`` or ``subject/module``),
  or a new one drafted from ``goal`` (``plan_ops.subject_new``: a draft
  plan the learner approves in the app, as any new subject).

Fixes of different modules run side by side, so each ask is checked against
what the model was shown: a module or subject added since sends the ask
back (``plan_conflict``), so two fixes never add the same thing twice.
"""

from __future__ import annotations

import json
import threading
from typing import TYPE_CHECKING, Any, Final

from tutor.curriculum import needs, plan_insert, plan_ops
from tutor.curriculum.errors import BAD_REQUEST, PLAN_CONFLICT, RequestError
from tutor.curriculum.modelcall import STRING, strict_object

if TYPE_CHECKING:
    from tutor.curriculum.context import Context
    from tutor.curriculum.flag_fix import Outcome
    from tutor.curriculum.flag_scan import Flagged

FIELDS: Final = {
    "module": strict_object({"title": STRING, "summary": STRING}),
    "subject": strict_object({"id": STRING, "goal": STRING}),
}
SYSTEM: Final = """\
- `module`: title "" unless a flag asks for more than a few cards can \
teach, e.g. a topic to learn first. Then a NEW module goes in right before \
this card's module and is taught first: its title, and a summary of what \
its cards must teach (the card writer reads it). Never one the subject's \
modules (listed below) already cover.
- `subject`: both "" unless a flag asks to learn a whole field first, one \
that is a subject of its own (e.g. Lean 4 before Lean proofs). `id`: an \
existing subject (listed below) that teaches it, or `subject/module` for \
just the module of it this card's module needs; else `goal`: the new \
subject's goal, in the learner's words. This card's module then waits until \
the learner has learnt it.
Still fix the card as far as one card can."""
_NEW_SUBJECT: Final = threading.Lock()  # one subject draft at a time


def _modules(ctx: Context, subject: str) -> list[dict[str, str]]:
    plan = ctx.subjects.plan(subject)
    mods = plan.modules if plan is not None else []
    return [{"id": m.id, "title": m.title, "summary": m.summary} for m in mods]


def parts(ctx: Context, flagged: Flagged) -> list[str]:
    """The prompt's plan parts; notes what was shown in ``flagged.seen``."""
    mods = _modules(ctx, flagged.subject)
    others = [s for s in ctx.subjects.subjects() if s != flagged.subject]
    flagged.seen = [m["id"] for m in mods]
    flagged.subjects = [flagged.subject, *others]
    listed = {
        s: {
            "goal": ctx.subjects.need_meta(s).goal,
            "modules": [f"{m['id']}: {m['title']}" for m in _modules(ctx, s)],
        }
        for s in others
    }
    return [
        "The subject's modules, in teaching order:\n"
        + json.dumps(mods, ensure_ascii=False),
        f"The learner's other subjects:\n{json.dumps(listed, ensure_ascii=False)}",
    ]


def _need(ctx: Context, flagged: Flagged, ask: dict[str, Any]) -> str:
    """The ``needs`` ref of the ``subject`` ask; "" when there is none."""
    ref, goal = (
        str(ask.get("id", "")).strip(),
        " ".join(str(ask.get("goal", "")).split()),
    )
    if ref:
        subject, module = needs.split(ref)
        known = subject in flagged.subjects and subject != flagged.subject
        if not known or (
            module and module not in {m["id"] for m in _modules(ctx, subject)}
        ):
            msg = f"subject.id {ref!r} is not another subject (or its module) listed"
            raise RequestError(BAD_REQUEST, msg)
        return ref
    if not goal:
        return ""
    with _NEW_SUBJECT:
        new = [s for s in ctx.subjects.subjects() if s not in flagged.subjects]
        if new:
            msg = f"new subjects {new} came meanwhile; ask again only if none fits"
            raise RequestError(PLAN_CONFLICT, msg)
        return str(plan_ops.subject_new({"text": goal}, ctx)["subject"])


def apply(ctx: Context, flagged: Flagged, reply: dict[str, Any], out: Outcome) -> None:
    """Act on the reply's ``subject`` and ``module`` asks; notes them in ``out``."""
    out.needs = _need(ctx, flagged, reply.get("subject") or {})
    if out.needs:
        needs.add(ctx, flagged.subject, flagged.module, out.needs)
    ask = reply.get("module") or {}
    out.bigger = " ".join(str(ask.get("title", "")).split())
    if out.bigger:
        about = (out.bigger, str(ask.get("summary", "")))
        out.module = plan_insert.insert_before(
            ctx, flagged.subject, flagged.module, about, flagged.seen
        )
