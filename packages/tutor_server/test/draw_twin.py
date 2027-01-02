"""Runs of ``draw-cards`` by the Python code, with every model call kept."""

import contextlib
import io
import json
import logging
import os
from pathlib import Path
import sys
import zlib

JOB = json.load(sys.stdin)
os.environ.update(TUTOR_DATA=JOB["root"], TUTOR_KEY=JOB["key"])

from tutor.curriculum import draw_cards
from tutor.curriculum.context import Context
from tutor.curriculum.errors import MODEL_ERROR, RequestError
from tutor.curriculum.subject_store import Change

logging.disable(logging.CRITICAL)
FIGURE = {
    "title": "a line",
    "x": [0, 1],
    "y": [0, 1],
    "axes": True,
    "items": [{"kind": "plot", "expr": "x"}],
}
RED = "void main() { gl_FragColor = vec4(1.0, 0.0, 0.0, 1.0); }"
calls = []
state = {"change": False, "fail": ""}


def shaded(source):
    """A drawing that is a shader."""
    return {"side": "back", "figure": None, "shader": {"title": "Ż", "source": source}}


DRAWINGS = [
    {"side": "back", "figure": FIGURE, "shader": None},
    shaded(RED),
    shaded("uniform vec2 u_mouse;\n" + RED + " // while"),
    shaded("void main() { while (true) {} }"),
    shaded("void main() { gl_FragColor = nothing; }\nint x = y;"),
    {"side": "top", "figure": FIGURE, "shader": None},
    {"side": "front", "figure": None, "shader": None},
    {"side": "back", "figure": {**FIGURE, "items": []}, "shader": None},
    None,
]


def model(system, prompt, schema):
    """A drawing for each card, picked by the words of the prompt."""
    got = error = None
    seed = zlib.crc32(prompt.encode()) + len(calls)
    if state["fail"] and seed % 3 == 0:
        error = state["fail"]
    else:
        ids = [json.loads(ln)["id"] for ln in prompt.split("\n") if ln.startswith("{")]
        drawn = [
            (cid, DRAWINGS[(seed + 5 * n) % len(DRAWINGS)]) for n, cid in enumerate(ids)
        ]
        got = {"cards": [{"id": cid, **one} for cid, one in drawn if one]}
        got["cards"] += [{"id": "zz"}, 5, *got["cards"][:1]]
    calls.append([system, prompt, schema, got, error])
    if error:
        raise RequestError(error, "no luck")
    return got


def wait(ctx):
    """The live server changes a card while the model draws."""
    if state["change"]:
        cards = ctx.subjects.cards("algebra")
        cards["c0-1"].rev += 1
        meta = ctx.subjects.need_meta("algebra")
        ctx.subjects.commit("algebra", meta, Change(cards=cards))


ctx = Context(
    Path(JOB["root"]),
    clock=lambda: 1_700_000_000_000,
    model=model,
    draft=model,
    outline=model,
    device="pc",
)
out = []
for run in JOB["runs"]:
    state["change"] = run["change"]
    state["fail"] = MODEL_ERROR if run["fail"] else ""
    said, complaint = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(said), contextlib.redirect_stderr(complaint):
        code = draw_cards.main(run["argv"], lambda _dir: ctx, wait)
    out.append([code, said.getvalue() + complaint.getvalue()])
json.dump({"out": out, "calls": calls}, sys.stdout)
