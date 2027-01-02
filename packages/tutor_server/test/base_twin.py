"""What the Python code says about each case of ``base_twin_test.dart``."""

import json
import logging
import sys
import time
from pathlib import Path

from tutor import clock_events, draft_scan, path_prompt, phone_index, sources
from tutor.curriculum import card_style, module_rows, quality

logging.disable(logging.CRITICAL)
job = json.load(sys.stdin)
folder = Path(job["folder"])
KEY = job["key"].encode()


def style(case):
    profile = case["profile"]
    laid = card_style.for_module(profile, "one")
    return [
        card_style.of(profile),
        card_style.limit(profile, 7),
        list(card_style.banned(profile)),
        card_style.named(card_style.banned(profile), *case["texts"]),
        laid,
        card_style.add("text", card_style.of(laid)),
    ]


def card(case):
    found = quality.problems(
        case["front"],
        case["back"],
        case["mnemonic"],
        hard=case["hard"],
        requires=case["requires"],
    )
    return [[list(p) for p in found], quality.describe(found)]


def states(case):
    rows = []
    for subject, module, done, at, key in case["make"]:
        made = module_rows.signed_row(
            rows, (subject, module), done=done, at=at, key=key.encode()
        )
        rows.append(made)
    rows += case["odd"]
    latest = module_rows.latest(rows, KEY)
    return [
        rows,
        [[*ref, done] for ref, done in latest.items()],
        sorted([*ref] for ref in module_rows.shadowed(rows, KEY, case["now"])),
    ]


def draft(pieces):
    scan = draft_scan.Scanner()
    said = []
    for piece in pieces:
        scan.feed(piece)
        said.append([scan.pictures(), scan.draft()])
    return said


def phone(steps):
    sessions = folder / "python" / "sessions"
    sessions.mkdir(parents=True)
    said = []
    for sid, dev, due in steps:
        phone_index.write(sessions, sid, dev, due=due)
        said.append([phone_index.newest(sessions, dev), phone_index.read(sessions)])
    return [said, (folder / "python" / phone_index.NAME).read_text()]


time.tzset()
json.dump(
    {
        "here": quality.__file__,
        "styles": [style(case) for case in job["styles"]],
        "cards": [card(case) for case in job["cards"]],
        "states": [states(case) for case in job["states"]],
        "drafts": [draft(case) for case in job["drafts"]],
        "paths": [path_prompt.section(case) for case in job["paths"]],
        "html": [[sources.html_text(t), sources.normalise(t)] for t in job["html"]],
        "times": [
            [clock_events.reply_time(*t), clock_events.activity_time(*t)]
            for t in job["times"]
        ],
        "phone": phone(job["phone"]),
    },
    sys.stdout,
)
