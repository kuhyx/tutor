"""What Python builds again from each transcript, and what it asks the model."""

import json
import logging
from pathlib import Path
import sys
from types import SimpleNamespace

from tutor import delivery, prompt, resume


job = json.load(sys.stdin)


def phone_of(mark):
    if mark is None:
        return None
    return [
        mark.dev,
        mark.lines,
        mark.last_t,
        mark.handed,
        mark.teaching,
        [list(span) for span in mark.blocked],
    ]


def state_of(path, said):
    found = resume.replay(path)
    if found is None:
        return None
    conv = found.conversation
    clock = conv.clock
    check = conv.check
    state = {
        "id": conv.session_id,
        "card": conv.card_id,
        "messages": conv.messages,
        "receipts": conv.receipts,
        "check": [
            check.open,
            check.passed,
            check.failed,
            check.mark,
            check.attempt,
            check.concept,
        ],
        "notes": list(conv.notes),
        "answered": conv.resumed.answered_id,
        "flags": [conv.follow_up, conv.card_done, conv.stopped],
        "cards": [list(conv.cards), list(conv.cards_done)],
        "clock": clock.snapshot(),
        "units": [
            [u.block, u.active_seconds, u.ended_at, u.checks_passed, u.checks_total]
            for u in found.unrecorded
        ],
        "pending": found.pending_at,
        "phone": phone_of(found.phone),
        "on_phone": resume.on_phone(path),
        "primer": resume.primer(conv.messages),
    }
    asked = []
    for text, words, device in said:
        asked.append(list(prompt.turn_prompt(conv, text, words, device)))
        resume.reprime(conv, conv.resumed.restarts_seen + 1)
    return {**state, "asked": asked}


out = [state_of(Path(path), job["said"]) for path in job["paths"]]
latest = [
    str(resume.latest_today(Path(job["folder"]), day) or "") for day in job["days"]
]
devices = []
for name in job["devices"]:
    try:
        devices.append(delivery.device(name))
    except ValueError as err:
        logging.warning("device refused: %s", err)
        devices.append(str(err))
when = [
    delivery.Delivery(sent, received).learner_at(now)
    for sent, received, now in job["when"]
]
json.dump(
    {
        "sessions": out,
        "latest": latest,
        "devices": devices,
        "when": when,
        "pictures": [list(prompt.image_check(labels)) for labels in job["labels"]],
    },
    sys.stdout,
)
