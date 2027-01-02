"""Cards for modules by the Python card maker, with every model call kept.

The fake model lives only here: the Dart side answers from the calls.
"""

import json
import logging
import os
from pathlib import Path
import re
import shutil
import sys

JOB = json.load(sys.stdin)
os.environ.update(TUTOR_DATA=JOB["root"], TUTOR_KEY=JOB["key"])

from tutor import sources
from tutor.curriculum import cardgen, coverage, unit_problems
from tutor.curriculum.context import Context
from tutor.curriculum.errors import MODEL_ERROR, RequestError
from tutor.curriculum.records import CardRec, Meta, Module, Plan
from tutor.curriculum.subject_store import Change
from tutor.postmortem import lessons

logging.disable(logging.CRITICAL)
LINE = "A heap keeps its largest key at the root of the tree for quick reads. "
TEXT = LINE + "Żółw number one walks along the tree of keys every day. " * 200
GOOD = "A heap keeps its largest key at the root"
PROBLEMS = [
    {"slug": "two-sum", "title": "Two Sum", "tags": ["array", "map"]},
    {"slug": "top-k", "title": "Top K", "tags": None},
]
calls = []


def card(cid, front=None, **more):
    """A good card, or what ``more`` makes of it."""
    return {
        "id": cid,
        "front": front or f"Where does a heap keep key {cid}?",
        "back": "At the root.",
        "mnemonic": "",
        "code": "",
        "source": 1,
        "excerpt": GOOD,
        "requires": ["c1"],
        **more,
    }


DRAFTS = {
    "c2": card("c2", "What is a heap, and why is it used?"),
    "c3": card("c3", back="It is usually at the root."),
    "c4": card("c4", excerpt="These words are in no source at all"),
    "c5": card("c5", mnemonic="bad for the judge"),
    "c6": card("c6", code="\n".join(f"  line{n} = '{'x' * 50}'" for n in range(12))),
    "c7": card("c7", source=9),
    "c8": card("c8", code="  a = 1\n    b = 2\n", back="$n!$ at the root."),
    "c10": card("c10", mnemonic="no verdict here"),
    "c11": card("c11", "What is a heap?"),
    "c12": "no card",
}
IDS = ["c1", *DRAFTS, "c9", "c1"]


def fixed(asked):
    """What the repair call returns for the one failing card."""
    cid = asked["id"]
    if cid == "c3":
        return []
    if cid == "c6":
        return [{**asked["card"], "fixes": cid}]
    made = [{**card(cid), "fixes": cid, "requires": []}]
    if cid == "c2":
        made.append({**card("c2b"), "fixes": cid, "front": "Why is a heap quick?"})
        made.append({**card("other"), "fixes": "other"})
    return made


def reply(system, prompt, schema):
    """One answer, by the form that is asked for."""
    fields = schema["properties"]
    if "titles" in fields:
        return {"titles": ["Heap (data structure)", "", "Binary heap"]}
    if "keep" in fields:
        return {"keep": [2, 1, 1, 99] if "few" not in prompt else [1], "why": ""}
    if "families" in fields:
        if "already drafted" in prompt:
            return {
                "cards": [card("g7"), card("g8")],
                "uncovered": ["top-k"],
                "families": [{"name": "k", "slugs": ["top-k"], "cards": ["g7"]}],
            }
        named = [f"{PRE}g{n}" for n in range(4)] + ["g0", "g1", "g2", "g3"]
        return {
            "cards": [card(f"g{n}") for n in range(5)],
            "uncovered": ["top-k"],
            "families": [{"name": "sum", "slugs": ["two-sum"], "cards": named}],
            "twins": [{"keep": "two-sum", "hold": "top-k"}],
        }
    if "cards" in fields:
        item = fields["cards"]["items"]["properties"]
        if "fixes" in item:
            listed = prompt.split("Failing cards:\n", 1)[1].split("\n\n<source", 1)[0]
            return {"cards": fixed(json.loads(listed)[0])}
        if "back" not in item:
            if "Broken" in prompt:
                raise RequestError(MODEL_ERROR, "the model call failed: Broken")
            return {"cards": [{"id": i, "front": f"Q {i}?"} for i in IDS] + [3]}
        cid = re.search(r"Write ONLY card `(\w+)`", prompt)[1]
        return {"cards": [DRAFTS.get(cid) or card(cid)]}
    listed = json.loads(prompt.rsplit("Cards:\n", 1)[1])
    if "broken" in fields["verdicts"]["items"]["properties"]:
        return {
            "verdicts": [
                {
                    "id": c["id"],
                    "why": "w",
                    "broken": ["one_term", "zz"] if "bad" in c["mnemonic"] else [],
                }
                for c in listed
                if "no verdict" not in c["mnemonic"]
            ]
        }
    mine = fields["verdicts"]["items"]["properties"]
    best = next(
        v["enum"][0]
        for v in mine.values()
        if "enum" in v and v["enum"][0] != listed[0]["id"]
    )
    return {
        "verdicts": [
            {
                **{k: "" for k in mine},
                "id": c["id"],
                "on_topic": "c9" not in c["id"],
                "best_module": best,
                "module": best,
                "why": "said",
            }
            for c in listed
        ]
    }


PRE = ""


def model(system, prompt, schema):
    """:func:`reply`, kept for the Dart side."""
    try:
        got = reply(system, prompt, schema)
    except RequestError as err:
        calls.append([system, prompt, schema, None, err.message])
        raise
    calls.append([system, prompt, schema, got, None])
    return got


def fetch(url):
    """The wiki API: two hits for a search, one text for each title."""
    if "list=search" in url:
        return json.dumps(
            {
                "query": {
                    "search": [{"title": "Heap tree"}, {"title": "Derby car rules"}]
                }
            }
        ).encode()
    title = re.search(r"titles=([^&]+)", url)[1].replace("+", " ")
    page = {"title": title.replace("%28", "(").replace("%29", ")"), "extract": TEXT}
    return json.dumps({"query": {"pages": [page]}}).encode()


def download(url):
    """A page that the learner named."""
    if "dead" in url:
        raise OSError("gone")
    return (b"short" if "short" in url else ("Notes\n" + TEXT).encode()), "text/plain"


def build(ctx, name, goal, profile, *, title="Heaps", ahead=False):
    """A subject with one taught module and one that waits for its cards."""
    meta = Meta(title=title, goal=goal, status="active", created=1)
    first = Module(id="m1", title="Trees", summary="what a tree is", prefixes=["t-"])
    second = Module(
        id="m2",
        title="Heaps",
        summary="how a heap keeps its keys",
        requires=["m1"] if ahead else [],
        prefixes=["h-"] if PRE else [],
    )
    first.status, second.status, second.pregenerated = "ready", "generating", ahead
    last = Module(id="m3", title="Sorting", summary="sorts with heaps", requires=["m2"])
    old = {
        f"t-{n}": CardRec(
            module="m1" if n < 3 else "m2",
            order=n + 1,
            front=f"Old {n}?",
            back="Yes.",
            source="https://x.org/a",
            excerpt=GOOD,
            suspended=n in (2, 4),
        )
        for n in range(5)
    }
    plan = Plan(rev=1, status="approved", notes="", modules=[first, second, last])
    ctx.subjects.commit(name, meta, Change(plan=plan, cards=old, profile=profile))


SCENES = {
    "plain": ("learn heaps", None, {}),
    "pinned": ("learn https://a.org/x, and https://b.org/dead.", None, {}),
    "dead": ("learn https://b.org/dead https://b.org/short", None, {}),
    "few": ("few words", None, {}),
    "broken": ("Broken", None, {}),
    "ahead": (
        "learn heaps",
        {"max_cards": 20, "card_style": "Short."},
        {"ahead": True},
    ),
    "banned": ("learn heaps", {"never_name": ["Żółw", "root"]}, {}),
    "leetcode-patterns": ("one-shot", None, {}),
}

LINES = [
    ("leetcode-patterns",),
    ("leetcode-patterns", "m2"),
    ("leetcode-patterns", "m9"),
    ("plain",),
]

sources._download = download
unit_problems.problems = lambda subject, module: PROBLEMS
root = Path(JOB["root"])
ctx = Context(
    root,
    clock=lambda: 1_700_000_000_000,
    model=model,
    draft=model,
    outline=model,
    fetch=fetch,
    device="pc",
)
for name, (goal, profile, more) in SCENES.items():
    build(ctx, name, goal, profile, **more)
lessons.record(
    "plain",
    {
        "unit": "u",
        "rev": 1,
        "fix": [{"pattern": "p", "why": "w"}],
        "keep": [{"opening": "it's", "toy": "t", "words": 9, "why": "y"}],
    },
)
shutil.copytree(root, JOB["copy"])
out = {name: cardgen.generate(ctx, name, "m2") for name in SCENES}
out["none"] = cardgen.generate(ctx, "plain", "m1")
lines = [coverage.lines(root, *args) for args in LINES]
json.dump({"out": out, "calls": calls, "lines": lines}, sys.stdout)
