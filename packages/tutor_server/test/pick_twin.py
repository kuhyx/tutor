"""What the Python pick, gates and advance say to the subjects of a folder."""

from dataclasses import asdict, replace
import json
import logging
from pathlib import Path
import sys

from tutor.curriculum import advance, no_card, pick, retained, rules
from tutor.curriculum.errors import RequestError
from tutor.curriculum.eventlog import EventLog, archived_subjects
from tutor.curriculum.fold import fold, without
from tutor.curriculum.subject_store import SubjectStore, meta_json, plan_json


class Context:
    """The part of the real context that these modules use."""

    def __init__(self, root):
        self.subjects = SubjectStore(root)
        self.log = EventLog(root)

    def fold(self):
        events = self.log.read()
        return without(fold(events), archived_subjects(events))


def said(ask):
    """What ``ask`` gives, or how it refuses."""
    try:
        return ask()
    except RequestError as err:
        logging.getLogger(__name__).warning("refused: %s", err)
        return [err.code, str(err), err.extra]


def views(ctx, folded, name, plan, now):
    """The plan as it is, with the due gate, refused modules and one module."""
    title = ctx.subjects.need_meta(name).title
    view = rules.View(name, plan, ctx.subjects.cards(name), title)
    first = plan.modules[0].id
    yield view
    yield replace(view, retained=retained.hold(ctx, folded, now, name), title="")
    yield replace(view, refused=frozenset({first}))
    yield replace(view, only=plan.modules[-1].id)


def asked(view, folded, now):
    """Each answer about one view."""
    ids = list(view.cards)[:: max(1, len(view.cards) // 40)]
    nxt = said(lambda: pick.pick(view, folded, None, now))
    skip = nxt if isinstance(nxt, str) else ""
    opened = view.plan.modules[0].id
    return {
        "next": nxt,
        "skip": said(lambda: pick.pick(view, folded, None, now, skip)),
        "picks": [said(lambda c=c: pick.pick(view, folded, c, now)) for c in ids],
        "inside": [
            said(lambda c=c: pick.explicit(view, folded, c, now, opened)[0])
            for c in ids
        ],
        "unknown": said(lambda: pick.pick(view, folded, "no-such", now)),
        "due": no_card.due_now(view, folded, now),
        "untaught": [[c, m.id] for c, m in pick.untaught(view, folded)],
        "recall": [rules.recall(view, m.id, folded) for m in view.plan.modules],
    }


def answer(root, times):
    """Every subject at each of ``times``, then what ``advance`` writes."""
    ctx = Context(root)
    folded = ctx.fold()
    names = ctx.subjects.subjects()
    out = {"names": names, "all": ctx.subjects.subjects(archived=True), "at": []}
    for now in times:
        one = {}
        for name in names:
            plan = ctx.subjects.plan(name)
            if plan is None or not plan.modules:
                continue
            one[name] = [
                asked(v, folded, now) for v in views(ctx, folded, name, plan, now)
            ]
        cards = {n: ctx.subjects.cards(n) for n in names}
        one["queue"] = retained.queue(cards, retained.subjects(ctx), folded, now)
        out["at"].append(one)
    out["read"] = {
        n: [
            meta_json(ctx.subjects.need_meta(n)),
            (p := ctx.subjects.plan(n)) and plan_json(p),
            {c: r.to_json() for c, r in ctx.subjects.cards(n).items()},
            [asdict(r.measure()) for r in ctx.subjects.cards(n).values()],
        ]
        for n in names
    }
    out["advance"] = advance.fold_and_advance(ctx)
    return out


jobs = json.load(sys.stdin)
json.dump([answer(Path(job["root"]), job["times"]) for job in jobs], sys.stdout)
