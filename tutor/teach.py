# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
r"""``python -m tutor teach``: another app's agent makes a subject on its own.

A project's agent (the PhD app's, say) turns that project's own notes into a
subject, so nobody copies a text into the app::

    python -m tutor teach --app phd-roadmap --title gpu-mvs \
        --goal "Teach me each idea and why it is used." \
        --note ~/src/gpu-mvs/DOCS-design.md --approve

* The goal is what the learner would type on Home: ``title: goal``. ``https``
  links in ``--goal`` are pages to teach from (``curriculum.webpages``).
* Each ``--note`` file is such a page too, under a :data:`HOST` address that
  no browser opens: its text goes into the source cache, so cards are written
  from it and their excerpts checked against it. The text's hash is in the
  address, because the cache never replaces a page.
* The request goes through the live server (``relay.local_send``), the one
  engine there is: this command never drafts a plan itself.
* One title is one subject, for good. The same call again prints it, or goes
  on waiting (exit 75); changed notes do not start his progress over.

It prints one JSON object: ``subject`` (what ``TutorView`` in the app opens),
``title``, ``status`` (``draft`` until approved, then ``active``) and
``modules``; or ``status: waiting`` (75), or ``status: failed`` + ``error`` (1).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import logging
from pathlib import Path
import sys
import time
from typing import TYPE_CHECKING, Any, Final
import uuid

import httpx

from tutor import sources
from tutor.curriculum import webpages, wiki
from tutor.curriculum.ids import slug, ulid, ulid_ms, valid_id
from tutor.curriculum.records import MAX_GOAL
from tutor.curriculum.subject_store import SubjectStore, read_json, write_json
from tutor.server import DEFAULT_PORT
from tutor.store import data_dir

if TYPE_CHECKING:
    from tutor.curriculum.records import Meta

_log = logging.getLogger(__name__)

HOST: Final = "https://notes.tutor.invalid"  # ``.invalid`` never resolves
PENDING: Final = 75  # call again: EX_TEMPFAIL, as the other tools
FORGET_MS: Final = 3_600_000  # an unanswered request this old was lost
_STEP_S: Final = 1.0


class TeachError(Exception):
    """Why there is no subject, in words for the agent that asked."""


def pages(app: str, name: str, text: str) -> list[tuple[str, str]]:
    """One note as ``(address, text)`` pages the card writer reads whole.

    It is shown only the first ``webpages.MAX_WORDS`` words of a page, so a
    longer note is cut between lines.
    """
    parts: list[list[str]] = [[]]
    words = 0
    for line in text.strip().lstrip("# ").splitlines(keepends=True):
        count = len(line.split())
        if parts[-1] and words + count > webpages.MAX_WORDS:
            parts.append([])
            words = 0
        parts[-1].append(line)
        words += count
    out: list[tuple[str, str]] = []
    for part in ("".join(lines) for lines in parts):
        digest = hashlib.sha256(part.encode()).hexdigest()[:10]
        out.append((f"{HOST}/{app}/{slug(Path(name).stem)}-{digest}", part))
    return out


def _read_notes(app: str, files: list[Path]) -> list[tuple[str, str]]:
    found: list[tuple[str, str]] = []
    for path in files:
        try:
            text = path.expanduser().read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError) as err:
            msg = f"cannot read the note {path}: {err}"
            raise TeachError(msg) from err
        if len(text.strip()) < wiki.MIN_CHARS:
            msg = f"{path} is too short: a note needs {wiki.MIN_CHARS} characters"
            raise TeachError(msg)
        found += pages(app, path.name, text)
    return found


class Lesson:
    """One title's way from notes to a subject, resumed by every call."""

    def __init__(self, args: argparse.Namespace) -> None:
        """Read the notes; ``TeachError`` if the tutor could not take them."""
        self.app, self.port, self.approve = args.app, args.port, args.approve
        if not valid_id(self.app):
            msg = "--app must be a short name like phd-roadmap"
            raise TeachError(msg)
        self.root = data_dir()
        self.store = SubjectStore(self.root)
        self.head = f"{' '.join(args.title.split())}: "
        self.notes = _read_notes(self.app, args.note)
        urls = "\n".join(url for url, _ in self.notes)
        self.goal = f"{self.head}{args.goal.strip()}\n\n{urls}".strip()
        if len(self.notes) > webpages.MAX_PINNED or len(self.goal) > MAX_GOAL:
            msg = (
                f"too much: a subject takes {webpages.MAX_PINNED} pages of "
                f"{webpages.MAX_WORDS} words, and a goal of {MAX_GOAL} characters"
            )
            raise TeachError(msg)
        key = hashlib.sha256(self.head.encode()).hexdigest()[:24]
        self.asked = self.root / "teach" / f"{key}.json"  # request -> its rid

    def find(self) -> tuple[str, Meta] | None:
        """The subject of this title, unless its draft failed."""
        seen = self.store.subjects()
        for subject in self.store.subjects(archived=True):
            meta = self.store.need_meta(subject)
            if meta.status == "failed" or not meta.goal.startswith(self.head):
                continue
            if subject not in seen:
                msg = (
                    f"he archived {subject}; if he wants it back: "
                    f"python -m tutor subject unarchive {subject}"
                )
                raise TeachError(msg)
            return subject, meta
        return None

    def step(self) -> dict[str, Any]:
        """Do the next thing; the finished subject, or what is waited for."""
        found = self.find()
        if found is None or found[1].status == "drafting":
            return self._ask("subject_new", {"text": self.goal})
        subject, meta = found
        plan = self.store.plan(subject)
        if self.approve and plan is not None and plan.status == "draft":
            body = {"subject": subject, "plan_rev": plan.rev}
            return self._ask("plan_approve", body)
        return {
            "subject": subject,
            "title": meta.title,
            "status": meta.status,
            "modules": [
                {"id": m.id, "title": m.title, "status": m.status}
                for m in (plan.modules if plan else [])
            ],
        }

    def _ask(self, kind: str, body: dict[str, Any]) -> dict[str, Any]:
        """Send ``kind`` once; its failure is raised and may be tried again."""
        asked = read_json(self.asked, {})
        asked = asked if isinstance(asked, dict) else {}
        what = f"{kind} {body.get('plan_rev', '')}".strip()  # a new plan asks anew
        rid = str(asked.get(what) or "")
        now = int(time.time() * 1000)
        if not rid or now - ulid_ms(rid) > FORGET_MS:
            for url, text in self.notes:
                sources.seed_text(url, text)
            rid = ulid(now)
            self._post(rid, kind, body, now)
            write_json(self.asked, {**asked, what: rid})
        result = self._result(rid)
        if result is not None and not result.get("ok"):
            write_json(self.asked, {k: v for k, v in asked.items() if k != what})
            error = result.get("error")
            raise TeachError(error["message"] if isinstance(error, dict) else kind)
        return {"status": "waiting", "for": kind}

    def _post(self, rid: str, kind: str, body: dict[str, Any], now: int) -> None:
        dev = str(uuid.uuid5(uuid.NAMESPACE_URL, f"{HOST}/{self.app}"))
        req = {"kind": kind, "dev": dev, "created": now, "body": body}
        url = f"http://127.0.0.1:{self.port}/api/relay/{rid}"
        try:
            reply = httpx.post(url, json=req, timeout=20)
        except httpx.HTTPError as err:
            msg = f"the tutor does not answer ({err}): is tutor.service up?"
            raise TeachError(msg) from err
        if reply.status_code != httpx.codes.ACCEPTED:
            msg = f"the tutor refused it: {reply.status_code} {reply.text}"
            raise TeachError(msg)

    def _result(self, rid: str) -> dict[str, Any] | None:
        """The live server's answer to ``rid`` (``relay.done``), once there."""
        path = self.root / "requests_done.jsonl"
        lines = path.read_text(encoding="utf-8").splitlines() if path.is_file() else []
        for line in reversed(lines):
            if rid in line:
                result = json.loads(line)["result"]
                return result if isinstance(result, dict) else {}
        return None


def run(args: argparse.Namespace) -> tuple[int, dict[str, Any]]:
    """Step until the subject is there or ``--wait`` is over."""
    until = time.monotonic() + args.wait
    try:
        lesson = Lesson(args)
        while True:
            state = lesson.step()
            if state["status"] != "waiting":
                return 0, state
            if time.monotonic() >= until:
                return PENDING, state
            time.sleep(_STEP_S)
    except TeachError as err:
        _log.warning("teach failed: %s", err)
        return 1, {"status": "failed", "error": str(err)}


def main(argv: list[str]) -> int:
    """CLI: one subject from ``--note`` files; 0 there, 75 call again, 1 failed."""
    parser = argparse.ArgumentParser(
        prog="python -m tutor teach",
        description=__doc__,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument("--app", required=True, help="which app asks: phd-roadmap")
    parser.add_argument("--title", required=True, help="names the subject, for good")
    parser.add_argument("--goal", required=True, help="what to learn, and why")
    parser.add_argument(
        "--note", type=Path, action="append", default=[], help="a text file to teach"
    )
    parser.add_argument("--approve", action="store_true", help="start the plan too")
    parser.add_argument("--wait", type=float, default=50, help="seconds (50)")
    parser.add_argument("--port", type=int, default=DEFAULT_PORT)
    code, state = run(parser.parse_args(argv))
    sys.stdout.write(json.dumps(state, ensure_ascii=False) + "\n")
    return code
