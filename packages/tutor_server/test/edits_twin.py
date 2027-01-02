"""The card edits of a job by the Python code, one after the other.

Each step gives its answer, or the code and the text of its refusal. Every model
call is kept: the Dart side answers from them.
"""

import json
import logging
import os
from pathlib import Path
import shutil
import sys

JOB = json.load(sys.stdin)
os.environ.update(TUTOR_DATA=JOB["root"], TUTOR_KEY=JOB["key"])

from tutor import sources
from tutor.curriculum import card_moves, card_ops, card_prereq, card_split, card_undo
from tutor.curriculum.card_edit import card_edit
from tutor.curriculum.context import Context
from tutor.curriculum.errors import RequestError
from tutor.curriculum.records import CardRec, Meta, Module, Plan
from tutor.curriculum.subject_store import Change

logging.disable(logging.CRITICAL)
S = "car"
calls = []


def model(system, prompt, schema):
    """A judge that hates the word `awful`, or a redraft that is short."""
    if "verdicts" in schema["properties"]:
        listed = json.loads(prompt.rsplit("Cards:\n", 1)[1])
        got = {
            "verdicts": [
                {
                    "id": c["id"],
                    "why": "w",
                    "broken": ["one_term"] if "awful" in c["front"] else [],
                }
                for c in listed
            ]
        }
    elif "stubborn" in prompt:
        got = {"front": "", "back": "x"}
    else:
        got = {
            "front": "What does oil do?",
            "back": "Oil cools the parts.",
            "quote": "oil",
        }
    calls.append([system, prompt, schema, got, None])
    return got


def download(url):
    """A page of the job."""
    if url not in JOB["pages"]:
        raise OSError("gone")
    return JOB["pages"][url].encode(), "text/plain"


def parts(raw):
    """The new cards of a step."""
    return [card_split.Part(**one) for one in raw]


def draw(ctx, drawings):
    """The ids of the cards that were drawn."""
    return sorted(card_ops.draw(ctx, S, drawings))


STEPS = {
    "edit": lambda ctx, body: card_edit(body, ctx),
    "restore": lambda ctx, body: card_undo.card_restore(body, ctx),
    "drop": lambda ctx, body: card_undo.card_remove(body, ctx),
    "rewrite": lambda ctx, cid, change: (
        card_ops.rewrite(ctx, S, cid, card_ops.Rewrite(**change)).rev
    ),
    "mnemonic": lambda ctx, cid, text: card_ops.mnemonic(ctx, S, cid, text).rev,
    "draw": draw,
    "add": lambda ctx, one: card_ops.add(ctx, S, card_ops.Draft(**one))[0],
    "remove": lambda ctx, cid: card_ops.remove(ctx, S, cid).tutor,
    "requires": lambda ctx, cid, ids: card_moves.set_requires(ctx, S, cid, ids)[1],
    "move": lambda ctx, cid, topic, before, after: (
        card_moves.move(ctx, S, cid, topic, (before, after)).order
    ),
    "split": lambda ctx, cid, new: card_split.split(ctx, S, cid, parts(new))[1],
    "prereq": lambda ctx, cid, new: card_prereq.prereq(ctx, S, cid, parts(new))[1],
}

sources._download = download
root = Path(JOB["root"])
ctx = Context(
    root,
    clock=lambda: 1_700_000_000_000,
    model=model,
    draft=model,
    outline=model,
    fetch=lambda url: b"{}",
    device="pc",
)
modules = [
    Module(
        id=f"m{n}",
        title=f"Topic {n}",
        summary="s",
        prefixes=[f"{'abc'[n]}-"][:n],
        cards=6,
    )
    for n in range(3)
]
for module in modules:
    module.status = "ready"
cards = {
    f"{m.prefixes[0] if m.prefixes else ''}k{n}{m.id}": CardRec(
        module=m.id,
        order=n + 1,
        front=f"Old {n} {m.id}?",
        back="Oil.",
        source="https://a.org/oil",
        excerpt="The oil cools the moving parts",
    )
    for m in modules
    for n in range(6)
}
for before, after in zip(list(cards), list(cards)[1:], strict=False):
    cards[after].requires = [before]
ctx.subjects.commit(
    S,
    Meta(title="Car", goal="g", status="active", created=1),
    Change(plan=Plan(rev=1, status="approved", notes="", modules=modules), cards=cards),
)
shutil.copytree(root, JOB["copy"])
out = []
for name, *args in JOB["steps"]:
    try:
        out.append(STEPS[name](ctx, *args))
    except RequestError as err:
        logging.warning("a refused step, as in Dart: %s", err)
        out.append([err.code, err.message])
json.dump({"out": out, "calls": calls}, sys.stdout)
