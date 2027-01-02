"""The fixes of flagged cards by the Python code, and its retries of outages."""

import json
import logging
import os
from pathlib import Path
import sys

JOB = json.load(sys.stdin)
os.environ.update(TUTOR_DATA=JOB["root"], TUTOR_KEY=JOB["key"])

from tutor import sources
from tutor.curriculum import flag_fix, flag_scan, lean_check, outage_retry
from tutor.curriculum.context import Context
from tutor.curriculum.errors import MODEL_ERROR, RequestError

logging.disable(logging.CRITICAL)
calls = []
now = [JOB["at"]]


def again(ctx, prompt):
    """He flags the card once more while the model writes."""
    card = json.loads(prompt.split("The flagged card:\n")[1].split("\n\nThe l")[0])
    subject = prompt.split("Subject: ")[1].split(";")[0]
    number = len(calls)
    event = {
        "dev": "phone",
        "eid": f"01KZZZZZZZZZZZZZZZZZZZ{number:04d}",
        "k": "flag",
        "at": now[0],
        "s": subject,
        "c": card["id"],
        "rev": ctx.subjects.cards(subject)[card["id"]].rev,
        "reason": "more",
    }
    ctx.log.append([event])


def model(system, prompt, schema):
    """The next answer of the job; a judge finds no fault."""
    if "verdicts" in schema["properties"]:
        listed = json.loads(prompt.rsplit("Cards:\n", 1)[1])
        got = {"verdicts": [{"id": c["id"], "why": "", "broken": []} for c in listed]}
    elif "before" in schema["properties"]:
        got = JOB["fixes"][len(calls) % len(JOB["fixes"])]
        if got and got["note"] == "again":
            again(ctx, prompt)
    else:
        got = JOB["plan"]
    calls.append([system, prompt, schema, got])
    if got is None:
        raise RequestError(MODEL_ERROR, "no luck")
    return got


def check(codes):
    """Lean, which refuses each proof with `bad` and each empty one."""
    return {k: "it is bad" for k, code in codes.items() if not code or "bad" in code}


def download(url):
    """A page of the job."""
    if url not in JOB["pages"]:
        raise OSError("gone")
    return JOB["pages"][url].encode(), "text/plain"


lean_check.check = check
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
out, recent = [], {}
for _ in range(JOB["rounds"]):
    now[0] += 1000
    flagged = flag_scan.open_cards(ctx)
    out.append(
        [[f.subject, f.module, f.card, [*f.eids], [*f.reasons]] for f in flagged]
    )
    for one in flagged:
        try:
            done = flag_fix.fix(ctx, one)
            out.append(
                [
                    done.ok,
                    done.note,
                    done.bigger,
                    done.module,
                    done.needs,
                    done.added,
                    done.rev,
                    done.tries,
                    done.why,
                ]
            )
        except RequestError as err:
            logging.warning("the model failed, as in Dart: %s", err)
            out.append([err.code, err.message])
for at in JOB["retries"]:
    out.append([list(one) for one in outage_retry.retry(ctx, at, recent)])
    for subject, _ in outage_retry.spent_drafts(ctx, at, recent):
        out.append([subject, outage_retry.redraft(ctx, subject)])
json.dump({"out": out, "calls": calls}, sys.stdout)
