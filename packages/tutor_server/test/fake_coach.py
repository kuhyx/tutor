#!/usr/bin/python3 -IS
"""The coach's program for ``coach_twin_test.dart``: both sides run a copy.

``call <name>`` answers once, as the real one. ``serve`` answers one call after
the other, each of them a line with its name and then the lines of that call.
"""

import json
from pathlib import Path
import sys

HOME = Path(__file__).parents[2]
BOX = [
    {"name": "XOR", "aliases": ["^"], "properties": ["self-inverse", "order-free"]},
    {"name": "Hash  Map", "aliases": ["dict"], "properties": ["lookup"]},
    {"name": "żółw", "aliases": [], "properties": ["ordered"]},
]
WORDS = {"self-inverse": "a^a=0", "order-free": "x", "lookup": "ż", "ordered": "z"}
ALGO = {
    "slug": "two-sum",
    "title": "Two Sum 🐢",
    "difficulty": "easy",
    "statement_md": "Return the indices.\n\nExample 1:\nInput: nums = [2,7], "
    'target = 9\nOutput: [0,1]\n\nExample 2:\nInput: nums = [3], target = "ż"\n'
    "Output: []",
    "starter": {"python3": "def twoSum(nums, target):\n    pass"},
}
SQL = {
    "slug": "reformat",
    "title": "Reformat",
    "difficulty": "odd",
    "kind": "sql",
    "statement_md": "Table: Department\n| id | revenue |\n\nOutput:\n"
    "| id | Jan_Revenue | ... |\n| 1 | 8 | |",
    "starter": {"mysql": "SELECT 1"},
}


class Refusal(dict):
    """The answer of a call that has no result."""


def read():
    """The next line of the tutor."""
    return json.loads(sys.stdin.readline())


def say(line):
    """Write a line to the tutor."""
    sys.stdout.write(json.dumps(line) + "\n")
    sys.stdout.flush()


def fail(kind, message):
    """Refuse the call."""
    return Refusal(error={"kind": kind, "message": message})


def toolbox(given):
    """The entries, with those of the tutor."""
    own = Path(given["own"])
    return BOX + (json.loads(own.read_text()) if own.exists() else [])


def fetch(given):
    """A problem by its name."""
    name = given["problem"]
    if name in {"lookup", "os", "value"}:
        return fail(name, f"no {name} 🐢")
    return SQL if name == "reformat" else ALGO


def check(given):
    """What the text says of itself, or what the model says."""
    text = given["text"]
    if "model" in text:
        say({"ask": {"system": "Żółw", "prompt": text, "schema": {"type": "object"}}})
        got = read()
        text = str(got["answer"]["missing"]) if "answer" in got else "error"
    if "short" in text:
        return {"verdict": "incomplete", "missing": ["ordered", "ż"]}
    return {"verdict": "pass" if "full" in text else "unverified", "missing": []}


def leaked(given):
    """The operations that only the reply names."""
    said = " ".join(given["said"]).lower()
    names = [entry["name"] for entry in toolbox(given)]
    return [
        n
        for n in names
        if n.lower() in given["reply"].lower() and n.lower() not in said
    ]


def add(given):
    """Keep an entry, unless its name says no."""
    if "no" in given["name"]:
        return fail("value", "no such property")
    own = Path(given.pop("own"))
    have = json.loads(own.read_text()) if own.exists() else []
    own.write_text(json.dumps([*have, given]))
    return None


def cards(given):
    """What Anki did."""
    fronts = " ".join(card["front"] for card in given["cards"])
    if "ordered" in fronts:
        return fail("os", "Anki żółw")
    return "Anki desktop not open" if "lookup" in fronts else "1 card -> Anki"


def log(given):
    """One kind of event cannot be written."""
    if given["event"] == "reveal":
        return fail("runtime", "the disk is full")
    return None


CALLS = {
    "fetch": fetch,
    "prompt": lambda given: "SYS " + given["statement"][:5],
    "check": check,
    "leaked": leaked,
    "toolbox": lambda given: {"entries": toolbox(given), "properties": WORDS},
    "add": add,
    "cards": cards,
    "log": log,
    "clusters": lambda _: [{"name": "bits", "problems": ["two-sum"]}],
    "due": lambda _: [{"slug": "two-sum", "due": "2027-02-03"}],
}


def answer(name):
    """Answer one call; whether it has a result."""
    given = read()
    if name not in {"leaked", "prompt"}:
        with (HOME / "calls.txt").open("a") as file:
            file.write(json.dumps([name, given]) + "\n")
    got = CALLS[name](given)
    say(got if isinstance(got, Refusal) else {"result": got})
    return not isinstance(got, Refusal)


if sys.argv[1] == "serve":
    for line in iter(sys.stdin.readline, ""):
        answer(json.loads(line))
else:
    sys.exit(0 if answer(sys.argv[2]) else 1)
