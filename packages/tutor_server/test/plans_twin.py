"""The plan requests of a job by the Python code, one after the other.

Each step gives its answer, or the code and the text of its refusal. Every model
call is kept: the Dart side must make the same ones in the same order.
"""

from dataclasses import asdict
import json
import logging
import os
from pathlib import Path
import sys

JOB = json.load(sys.stdin)
os.environ.update(TUTOR_DATA=JOB["root"], TUTOR_KEY=JOB["key"])

from tutor import sources
from tutor.curriculum import plan_insert, pregen_auto, regen
from tutor.curriculum.context import Context
from tutor.curriculum.errors import MODEL_ERROR, RequestError
from tutor.curriculum.handlers import BUILD_HANDLERS
from tutor.curriculum.subject_store import Change

logging.disable(logging.CRITICAL)
calls = []
now = [JOB["at"]]


def model(system, prompt, schema):
    """The next plan of the job, or a verdict for each card."""
    if "verdicts" in schema["properties"]:
        listed = json.loads(prompt.rsplit("Cards:\n", 1)[1])
        form = schema["properties"]["verdicts"]["items"]["properties"]
        ids, cards = form["module"]["enum"], form["repeats"]["enum"]
        got = {
            "verdicts": [
                {
                    "id": c["id"],
                    "on_topic": (len(calls) + n) % 5 != 0,
                    "reason": "ż",
                    "module": ids[0 if (len(calls) + n) % 3 else -1],
                    "repeats": cards[0 if (len(calls) + n) % 4 else -1],
                }
                for n, c in enumerate(listed)
            ]
        }
    else:
        got = JOB["plans"][len(calls) % len(JOB["plans"])]
    calls.append([system, prompt, schema, got])
    if got is None:
        raise RequestError(MODEL_ERROR, "no luck")
    return got


def download(url):
    """A page of the job."""
    if url not in JOB["pages"]:
        raise OSError("gone")
    return JOB["pages"][url].encode(), "text/plain"


def prepared(ctx, body):
    """The body with the ids, the revision and the modules of this moment."""
    body = dict(body)
    if isinstance(body.get("subject"), int):
        every = ctx.subjects.subjects(archived=True)
        body["subject"] = every[body["subject"] % len(every)]
    plan = None
    if body.get("subject") in ctx.subjects.subjects(archived=True):
        plan = ctx.subjects.plan(body["subject"])
    modules = plan.modules if plan else []
    if body.get("plan_rev") == "now":
        body["plan_rev"] = plan.rev if plan else 1
    if isinstance(body.get("modules"), list):
        body["modules"] = [
            one
            for raw in body["modules"]
            for one in (
                [asdict(m) for m in modules]
                if raw == "keep"
                else [modules[raw % len(modules)].id]
                if isinstance(raw, int) and modules
                else [raw]
            )
        ]
    if isinstance(body.get("module"), int):
        body["module"] = modules[body["module"] % len(modules)].id if modules else "no"
    return body


def insert(ctx, body):
    """A module of a flag; he saw all modules but the last `unseen` ones."""
    plan = ctx.subjects.plan(body["subject"])
    ids = [m.id for m in plan.modules] if plan else []
    return plan_insert.insert_before(
        ctx,
        body["subject"],
        body["module"],
        (body["title"], body["summary"]),
        ids[: max(0, len(ids) - body["unseen"])],
    )


def change(ctx, body):
    """What other parts of the server do: an end, a failure, cards."""
    subject = body["subject"]
    meta, plan = ctx.subjects.need_meta(subject), ctx.subjects.plan(subject)
    if "status" in body:
        meta.status = body["status"]
    for module in plan.modules if plan else []:
        if module.id == body["module"]:
            module.status, module.cards = body["to"], body["cards"]
            module.error = "it failed" if body["to"] == "failed" else None
    ctx.subjects.commit(subject, meta, Change(plan=plan))


def quiet(ctx, body):
    """All modules are ready, so that the next new one can be written ahead."""
    plan = ctx.subjects.plan(body["subject"])
    for module in plan.modules if plan else []:
        module.status, module.pregenerated = "ready", False
    meta = ctx.subjects.need_meta(body["subject"])
    ctx.subjects.commit(body["subject"], meta, Change(plan=plan))


OTHERS = {
    "quiet": quiet,
    "insert": insert,
    "change": change,
    "stock": lambda ctx, _: [list(one) for one in pregen_auto.queue(ctx, now[0])],
    "renew": lambda ctx, body: regen.regenerate(ctx, body["subject"], body["module"]),
}

sources._download = download
ctx = Context(
    Path(JOB["root"]),
    clock=lambda: now[0],
    model=model,
    draft=model,
    outline=model,
    fetch=lambda url: b"{}",
    device="pc",
)
out = []
for name, raw in JOB["steps"]:
    now[0] += 1000
    body = prepared(ctx, raw)
    try:
        if name in OTHERS:
            out.append(OTHERS[name](ctx, body))
        else:
            out.append(BUILD_HANDLERS[name](body, ctx))
    except RequestError as err:
        logging.warning("a refused step, as in Dart: %s", err)
        out.append([err.code, err.message])
json.dump({"out": out, "calls": calls}, sys.stdout)
