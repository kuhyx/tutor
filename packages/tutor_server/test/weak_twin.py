"""What the Python code makes of made-up checks, taps and weak turns."""

import copy
import json
import os
from pathlib import Path
import sys


from tutor import isolation, local_model, local_session, picked, weak_model
from tutor.clock import EngagementClock
from tutor.conversation import Conversation
from tutor.models import TutorTurn
from tutor.phone import llama

job = json.load(sys.stdin)
os.environ["TUTOR_LOCAL_MODEL_URL"] = job["server"] + "/"


def state(talk):
    check = talk.check
    return [
        [check.open, check.passed, check.failed, check.mark, check.attempt],
        check.concept,
        [talk.card_id, talk.card_done, talk.stopped, talk.follow_up],
        [list(talk.cards), list(talk.cards_done), list(talk.notes)],
        list(talk.messages),
        talk.clock.snapshot(),
    ]


def repaired(how, logged, check):
    logged = copy.deepcopy(logged)
    message = {
        "text": logged["message"],
        **{k: logged[k] for k in ("check", "check_result", "questions", "choices")},
    }
    return [how(logged, message, check), logged, message]


def step(talk, at, what, value):
    if what == "turn":
        check = talk.check
        late = weak_model.late_pass(value["check_result"], check)
        fixes = [
            repaired(how, value, check)
            for how in (picked.end_on_pass, picked.refuse, weak_model.normalise)
        ]
        turn = TutorTurn(
            message="m",
            low_effort=False,
            questions=("q",),
            check={"question": "q"},
            check_result=value["check_result"],
        )
        ends = [
            weak_model.ends_on_pass(turn, backend, check, tap=tap)
            for backend in ("claude", "free", "local")
            for tap in (True, False)
        ]
        said = [
            late,
            fixes,
            [[t.card_done, t.check is None, len(t.questions)] for t in ends],
            [weak_model.may_end(b, check) for b in ("claude", "free", "local")],
        ]
        talk.clock.tutor_message(at)
        return [*said, talk.apply_checks(value, at)]
    if what == "reply":
        talk.clock.user_reply(at, value, low_effort=False)
        return [picked.tapped(value), picked.restates(value)]
    if what == "done":
        return talk.mark_card_done()
    if what == "set":
        return talk.set_done(value[0], done=value[1])
    if what == "reopen":
        return talk.reopen(at)
    return talk.switch_card(value, f"front of {value}")


said = {"talks": []}
for steps in job["talks"]:
    talk = Conversation("s", "c0", EngagementClock(0.0))
    said["talks"].append([[step(talk, *one), state(talk)] for one in steps])
transcript = Path(job["transcript"])
said["cards"] = sorted(weak_model.local_cards(transcript))
said["none"] = sorted(weak_model.local_cards(transcript / "no"))
said["texts"] = [
    picked.NEW_CASE,
    picked.REFUSED,
    picked.DROPPED,
    *picked.note(tap=True),
    *picked.note(tap=True, check_open=False),
    *picked.note(tap=False),
    weak_model.ADDENDUM,
    local_session.RECAP,
    isolation._ASK,
]
chat = [{"role": "user", "content": "zażółć"}, {"role": "assistant", "content": "a"}]
form = {"type": "object"}
said["local"] = [local_model.ready()]
said["local"] += [local_model.chat("rules", chat, form) for _ in range(job["asks"])]
os.environ[llama.ENV] = job["server"] + "/phone/"
said["phone"] = [local_model.ready()]
said["phone"] += [local_model.ask("rules", "q", form) for _ in range(job["asks"])]
said["phone"] += [local_model.ask("r" * 6500, "q", form)]
json.dump(said, sys.stdout)
