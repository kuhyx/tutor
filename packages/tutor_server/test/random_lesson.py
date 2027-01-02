"""The Python engine with what stands in for its model; the job is ``JOB``."""

import asyncio
import copy
import json
import logging
import os
from pathlib import Path
import sys
import time
from types import SimpleNamespace

JOB = json.load(sys.stdin)
os.environ.update(TUTOR_KEY=JOB["key"], TUTOR_THEORY_PHASE=JOB["phase"])

from tutor import (
    backend_mode,
    cardflow,
    choices,
    commons,
    diagrams,
    engine,
    images,
    learn_module,
    media,
    sources,
    store,
    unavailable,
)
from tutor.curriculum.context import Context
from tutor.curriculum.errors import RequestError
from tutor.curriculum.stats import stats
from tutor.delivery import Delivery
from tutor.relay.errors import RequestError as RelayError
from tutor.session import Reply, SessionError, TutorSession

if os.environ.get("TWIN_LOG"):
    logging.basicConfig(filename=os.environ["TWIN_LOG"], level=logging.INFO)
else:
    logging.disable(logging.CRITICAL)

NOW = [0.0]
format_time = time.strftime
time.time = lambda: NOW[0]
time.strftime = lambda form, at=None: format_time(form, at or time.localtime(NOW[0]))
choices._RANDOM = SimpleNamespace(shuffle=lambda _: None, sample=lambda all, _: all)


def model(_system, prompt, schema):
    """A judge that hates the word `awful`, or a short redraft."""
    if "verdicts" not in schema["properties"]:
        return {"front": "What does oil do?", "back": "It cools.", "quote": "oil"}
    listed = json.loads(prompt.rsplit("Cards:\n", 1)[1])
    return {
        "verdicts": [
            {
                "id": c["id"],
                "why": "w",
                "broken": ["one_term"] if "awful" in c["front"] else [],
            }
            for c in listed
        ]
    }


def download(url):
    """A page of the job."""
    if url not in JOB["pages"]:
        raise OSError("gone")
    return JOB["pages"][url].encode(), "text/plain"


def fetch(term):
    """A picture that depends on the term alone."""
    if "none" in term:
        return None
    if "broken" in term:
        raise commons.SearchError("Commons search refused: luck")
    name = term[:3]
    return images.CommonsImage(
        term, f"{name}.png", f"{name}.png", "A", "CC", "l", f"https://c/{name}"
    )


def render(spec):
    """The name of a drawing."""
    if spec["title"] == "bad":
        raise diagrams.DiagramError("no circuit")
    return ["drawn.svg"]


sources._download = download
images.fetch = media.images.fetch = fetch
images.content_block = lambda image: {"type": "image", "source": image.title}
diagrams.render = render
cardflow.Context = lambda root, clock: Context(
    root,
    clock=clock,
    model=model,
    draft=model,
    outline=model,
    fetch=lambda _url: b"{}",
    device="pc",
)


class Session(TutorSession):
    """Answers with the next reply of the lesson."""

    def __init__(self, system, lesson):
        """Keep the system prompt."""
        self.lesson = lesson
        self.backend, self.restarts = "claude", 0
        lesson.asked.append(["system", system])

    async def ask_raw(self, prompt, on_trace=None):
        """The next scripted reply."""
        del on_trace
        if not self.lesson.replies:
            raise RuntimeError("more questions than in Dart")
        reply = self.lesson.replies.pop(0)
        self.lesson.asked.append(["ask", copy.deepcopy(prompt)])
        NOW[0] += reply["takes"]
        if "restarts" in reply:
            self.restarts += 1
        if "error" in reply:
            raise SessionError(reply["error"])
        self.backend = reply["backend"]
        return Reply(
            copy.deepcopy(reply["turn"]), reply["text"], {}, 0, 0.25, reply["trace"]
        )

    async def close(self):
        """Count it."""
        self.lesson.asked.append(["close"])


class Lesson:
    """One data folder and its engine."""

    def __init__(self, case):
        """With the replies of all its turns."""
        self.root = Path(case["root"])
        self.replies, self.asked, self.made = case["replies"], [], 0
        self.store = store.Store(self.root)
        engine.uuid = SimpleNamespace(uuid4=self.mark)
        self.restart()

    def mark(self):
        """The random part of an id."""
        self.made += 1
        return SimpleNamespace(hex=f"{self.made:04x}")

    def restart(self):
        """A new engine, as after a restart of the server."""
        self.engine = engine.Engine(
            store=self.store,
            now=lambda: NOW[0],
            session_factory=lambda system: Session(system, self),
            simulated_time=True,
        )

    async def run(self, step):
        """What one step gives."""
        one, op = self.engine, step["op"]
        path = self.root / "sessions" / f"{step.get('session')}.jsonl"
        if op == "start":
            return await one.start(
                step["card"],
                step["subject"],
                device=step["device"],
                struggling=step["struggling"],
            )
        if op == "reply":
            return await one.reply(
                step["text"],
                step["ahead"],
                step["id"],
                Delivery(step["sent"], step["received"], step["device"]),
            )
        if op == "next":
            return await one.next_card(device=step["device"])
        if op == "stop":
            return await one.stop()
        if op == "done":
            return await one.set_card_done(
                step["card"], done=step["done"], subject=step["subject"]
            )
        if op == "resume":
            return await one.resume_session(path)
        if op == "follow":
            return await one.follow_up_open(path)
        if op == "continue":
            return [await one.continue_subject(step["subject"]), one.state()]
        if op == "module":
            body = {**step, "card": None}
            return [await learn_module.start(one, body, step["device"]), one.state()]
        if op == "restart":
            self.restart()
            return [self.engine.resume_latest(), self.engine.state()]
        if op == "backfill":
            one.backfill_today()
            return one.state()
        if op == "phone":
            return [one.pay_phone(step["session"]), one.state()]
        if op == "stats":
            if step["outage"]:
                unavailable.record("network", NOW[0], root=self.root)
            return stats(one.ctx)
        one.record_module_states()
        return one.cards()

    async def said(self, step):
        """The same, or why it was refused, and what the model was asked."""
        NOW[0] = max(NOW[0], step["at"])
        self.asked = []
        try:
            result = copy.deepcopy(await self.run(step))
        except (RequestError, RelayError) as exc:
            logging.warning("refused: %s", exc)
            result = ["refused", exc.code, str(exc)]
        except (RuntimeError, ValueError, OSError) as exc:
            logging.warning("failed: %s", exc)
            result = ["failed", str(exc)]
        return [result, self.asked]


def begin(case):
    """The lesson of ``case``, before its first step."""
    os.environ["TUTOR_DATA"] = case["root"]
    NOW[0] = 0.0
    backend_mode.FREE.set(case["free"])
    return Lesson(case)
