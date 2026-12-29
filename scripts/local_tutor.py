#!/usr/bin/env python3
# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The real tutor on one local subject, with no Firebase account.

The app and the server talk to a database emulator on 127.0.0.1, as the agent
E2E does (``e2e_server.py``). Claude gets the cards, the chat and the source
files that it reads. A *kit* is a folder with ``subject.json`` (``id``,
``title``, ``goal``, maybe ``notes``), ``deck/``, ``profile.json`` and maybe
``extra_rules.md`` and ``exam.json`` (``local_exam.py``). Progress stays in
``$TUTOR_DATA``; each start publishes it into the empty emulator again. Run by
``scripts/local_tutor.sh``, which sets the ``TUTOR_*`` paths that the tutor
reads on import.
"""

from __future__ import annotations

import argparse
import asyncio
import base64
import contextlib
from dataclasses import replace
import json
import os
from pathlib import Path
import time
from typing import TYPE_CHECKING, Any, Final

from e2e_key import SANDBOX_PASSPHRASE
import e2e_server
import httpx
from local_exam import READ_ONLY, Exam
import uvicorn

from tutor import cards, credit
from tutor.curriculum import card_rules, migrate
from tutor.curriculum.ids import device_id
from tutor.curriculum.records import Meta
from tutor.curriculum.subject_store import Change, SubjectStore
from tutor.engine import Engine
from tutor.models import TutorTurn
from tutor.relay import cli, phases
from tutor.relay.worker import Relay, running
from tutor.server import create_app
from tutor.session import Reply, isolated_options

if TYPE_CHECKING:
    from collections.abc import AsyncIterator

    from claude_agent_sdk import ClaudeAgentOptions
    from starlette.applications import Starlette

    from tutor.delivery import Delivery
    from tutor.ledger_io import Paths
    from tutor.session import Prompt
    from tutor.trace import Observer

EXAM: Final = "exam-"  # a card with this id prefix asks the exam question after it


def import_kit(kit: Path, data: Path) -> str:
    """Make the kit's deck a subject, once; its progress is kept after that."""
    about = json.loads((kit / "subject.json").read_text(encoding="utf-8"))
    subject = str(about["id"])
    store, now = SubjectStore(data), int(time.time() * 1000)
    if store.meta(subject) is None:
        plan, found = migrate.seed(cards.load_deck(kit / "deck"), now)
        plan.notes = about.get("notes", "")
        card_rules.check_set(found, {m.id: m for m in plan.modules})
        profile = json.loads((kit / "profile.json").read_text(encoding="utf-8"))
        profile["subject"] = subject
        change = Change(plan=plan, cards=found, concepts=[], profile=profile)
        meta = Meta(about["title"], about["goal"], "active", now, origin="seed")
        store.commit(subject, meta, change)
    return subject


def publish(db: str, data: Path, subject: str) -> None:
    """Fill the empty emulator so that a browser of an earlier start sees this one.

    The app keeps its copy of the subjects while ``rev/catalog`` is the same, and
    reads what its key does not open as absent. An empty emulator has no number
    and gets a new key: an old copy would stay, and an open tab would find no
    subject. So each start gets a new number and the same key header.
    """
    header, kept = f"{db}/tutor/e2e.json", data / "e2e_header.json"
    if kept.is_file():
        httpx.put(header, content=kept.read_bytes()).raise_for_status()
    asyncio.run(e2e_server.seed(db, subject))
    kept.write_bytes(httpx.get(header).raise_for_status().content)
    rev = {"catalog": int(time.time())}
    httpx.patch(f"{db}/tutor/v1-e2e/rev.json", json=rev).raise_for_status()


class LocalSession(phases.PhasedSession):
    """The tutor's own session, without pictures from the web and card edits."""

    async def ask(
        self, prompt: Prompt, on_trace: Observer | None = None
    ) -> tuple[TutorTurn, Reply]:
        """One turn of the tutor."""
        turn, reply = await super().ask(prompt, on_trace)
        bare = replace(turn, images=(), diagram=None, shader=None, card_edits=())
        return bare, reply


class ExamSession(LocalSession):
    """One exam question; :class:`Exam` decides on the pass."""

    def __init__(
        self,
        options: ClaudeAgentOptions,
        sink: phases.PhaseSink,
        engine: LocalEngine,
        exam: Exam,
        qid: str,
    ) -> None:
        """Ask question ``qid`` of ``exam``."""
        super().__init__(options, sink)
        self.engine, self.exam, self.qid = engine, exam, qid

    async def ask(
        self, prompt: Prompt, on_trace: Observer | None = None
    ) -> tuple[TutorTurn, Reply]:
        """The question first, then the check of each answer."""
        del prompt, on_trace  # the prompt also holds engine notes: `said` does not
        said, self.engine.said = self.engine.said, ""
        nothing = Reply(None, "", {}, 0, 0.0)
        if not said:
            text = "Answer in your own words, without notes. Grammar does not matter."
            asked = (self.exam.question(self.qid),)
            return TutorTurn(text, low_effort=False, questions=asked), nothing
        self._sink("thinking")
        kept, wrong, reply = await self.exam.answer(self.qid, said)
        points = f"{len(kept['met'])} of {self.exam.points(self.qid)} points made."
        feedback = f"{points} Not true: {wrong}" if wrong else points
        result = {"passed": kept["passed"], "feedback": feedback}
        done = kept["passed"]
        turn = TutorTurn(reply, low_effort=False, check_result=result, card_done=done)
        return turn, nothing


class LocalEngine(Engine):
    """The tutor's engine; it keeps the learner's plain text for the exam."""

    said = ""

    async def reply(
        self,
        text: str,
        advance_s: float = 0.0,
        msg_id: str = "",
        via: Delivery | None = None,
    ) -> dict[str, Any]:
        """One reply; ``said`` lives as long as the call."""
        self.said = text
        try:
            return await super().reply(text, advance_s, msg_id, via)
        finally:
            self.said = ""


def daily_target(ts: float, *, paths: Paths | None = None) -> int:
    """The fixed target: a local subject has no ledger to read one from."""
    del ts, paths
    return credit.DAILY_TARGET_MINUTES


def load_exam(kit: Path, source: Path, data: Path) -> Exam | None:
    """The kit's exam, if it has one."""
    spec = kit / "exam.json"
    if not spec.is_file():
        return None
    fronts = {c.id: c.front for c in cards.load_deck(kit / "deck")}
    asked = json.loads(spec.read_text(encoding="utf-8"))
    return Exam(asked, data / "exam.json", source, fronts)


def build(args: argparse.Namespace, data: Path) -> Starlette:
    """The web app and the relay on the emulator, in one process."""
    sink, exam = phases.PhaseSink(), load_exam(args.kit, args.source, data)
    rules = args.kit / "extra_rules.md"
    extra = rules.read_text(encoding="utf-8") if rules.is_file() else ""

    def factory(prompt: str) -> LocalSession:
        base = isolated_options(f"{prompt}\n{extra}", cwd=args.source)
        options = replace(base, tools=READ_ONLY)
        card = engine.card.id if engine.card else ""
        if exam is not None and card.startswith(EXAM):
            return ExamSession(options, sink, engine, exam, card.removeprefix(EXAM))
        return LocalSession(options, sink)

    engine = LocalEngine(session_factory=factory, credit_fn=lambda _blocks, _sid: [])
    cli.prepare(engine)
    app = create_app(engine, port=args.port)
    inner = app.router.lifespan_context

    @contextlib.asynccontextmanager
    async def lifespan(host: Starlette) -> AsyncIterator[None]:
        rtdb = e2e_server.emulator(args.db)
        relay = Relay(engine, rtdb, sink, time.time, lambda: SANDBOX_PASSPHRASE)
        async with inner(host), running(relay):
            yield

    app.router.lifespan_context = lifespan
    return app


def main() -> int:
    """CLI entry (see the module docstring)."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--db", required=True, help="emulator, http://127.0.0.1:N")
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--kit", type=Path, required=True)
    parser.add_argument("--source", type=Path, required=True, help="Claude reads it")
    args = parser.parse_args()
    data = Path(os.environ["TUTOR_DATA"])
    data.mkdir(parents=True, exist_ok=True)
    device_id(data / "device_id")
    e2e_server.check_sandbox(data, args.port)
    key = Path(os.environ["TUTOR_KEY"])
    if not key.is_file():  # it signs the local rows
        key.write_text(base64.b64encode(os.urandom(32)).decode(), encoding="utf-8")
    e2e_server.isolate_secrets(data)
    credit.target_minutes = daily_target
    publish(args.db, data, import_kit(args.kit, data))
    uvicorn.run(
        build(args, data), host="127.0.0.1", port=args.port, log_level="warning"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
