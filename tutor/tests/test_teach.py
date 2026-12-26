# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``python -m tutor teach``: another app's agent makes a subject on its own."""

from __future__ import annotations

import json
import logging
import time
from typing import TYPE_CHECKING, Any

import httpx
import pytest

from tutor import __main__ as entry
from tutor import sources, teach
from tutor.curriculum import plan_ops, webpages
from tutor.curriculum.errors import RequestError
from tutor.curriculum.ids import ulid
from tutor.relay import protocol
from tutor.relay.done import DoneMap
from tutor.tests._cur import T0, Fakes, make_ctx

if TYPE_CHECKING:
    from pathlib import Path

NOTE = "# My design\n\n" + "A plane is a depth and a normal. " * 60
GOAL = "Teach me each idea."
PLAN = {
    "title": "PatchMatch stereo",
    "notes": "",
    "modules": [
        {"id": "planes", "title": "Planes", "summary": "What a plane is."},
        {"id": "sweeps", "title": "Sweeps", "summary": "", "requires": ["planes"]},
        {"id": "fusion", "title": "Fusion", "summary": "", "requires": ["sweeps"]},
    ],
    "profile": {},
}


class LiveTutor:
    """The live server: it checks a request as the relay does and answers it."""

    def __init__(self, root: Path) -> None:
        self.ctx, self.fakes = make_ctx(root, Fakes(replies=[PLAN]))
        self.ctx.text = sources.page_text
        self.done = DoneMap(root / "requests_done.jsonl", T0 / 1000)
        self.kinds: list[str] = []
        self.answers = True  # False: it takes requests and is busy
        self.code = 202

    def post(self, url: str, *, json: dict[str, Any], timeout: float) -> httpx.Response:
        assert timeout > 0
        assert url.startswith("http://127.0.0.1:8778/api/relay/")
        if self.code != 202:
            return httpx.Response(self.code, json={"error": "offline"})
        request = protocol.validate(url.rsplit("/", 1)[1], json)
        self.kinds.append(request.kind)
        if self.answers:
            self.answer(request)
        return httpx.Response(202, json={"rid": request.rid})

    def answer(self, request: protocol.Request) -> None:
        run = {
            "subject_new": plan_ops.subject_new,
            "plan_approve": plan_ops.plan_approve,
        }
        try:
            data = run[request.kind](request.body, self.ctx)
            result: dict[str, Any] = {"ok": True, "data": data}
        except RequestError as err:
            logging.getLogger(__name__).warning("%s: %s", request.kind, err)
            result = {"ok": False, "error": {"code": err.code, "message": err.message}}
        self.done.add(request.rid, T0 / 1000, request.dev, request.kind, result)


@pytest.fixture
def live(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> LiveTutor:
    monkeypatch.setenv("TUTOR_DATA", str(tmp_path / "data"))
    monkeypatch.setattr(sources, "CACHE_DIR", tmp_path / "src-cache")
    (tmp_path / "data").mkdir(exist_ok=True)
    server = LiveTutor(tmp_path / "data")
    monkeypatch.setattr(httpx, "post", server.post)
    monkeypatch.setattr(time, "sleep", lambda _s: None)
    return server


@pytest.fixture
def note(tmp_path: Path) -> Path:
    path = tmp_path / "DOCS-design.md"
    path.write_text(NOTE, encoding="utf-8")
    return path


def _teach(capsys: pytest.CaptureFixture[str], *more: str) -> tuple[int, Any]:
    argv = ["teach", "--app", "phd-roadmap", "--title", "gpu-mvs", "--goal", GOAL]
    code = entry.main([*argv, "--wait", "0", *more])
    return code, json.loads(capsys.readouterr().out)


def test_one_call_makes_and_approves_a_subject_from_private_notes(
    live: LiveTutor, note: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    code, out = _teach(capsys, "--note", str(note), "--approve", "--wait", "5")

    assert code == 0
    assert live.kinds == ["subject_new", "plan_approve"]
    assert out["subject"] == "gpu-mvs-teach-me-each-idea"
    assert (out["title"], out["status"]) == ("PatchMatch stereo", "active")
    assert [m["id"] for m in out["modules"]] == ["planes", "sweeps", "fusion"]
    meta = live.ctx.subjects.need_meta(out["subject"])
    [page] = webpages.pinned(meta.goal)
    assert page.startswith("https://notes.tutor.invalid/phd-roadmap/docs-design-")
    # The cards are written from, and checked against, his own words.
    assert sources.page_text(page).startswith("My design\n")
    assert sources.check_excerpt("c", page, "a depth and a normal") is None
    assert "My design" in live.fakes.prompts[0][1]


def test_a_second_call_finds_the_subject_and_sends_nothing(
    live: LiveTutor, note: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    first = _teach(capsys, "--note", str(note), "--approve", "--wait", "5")
    assert _teach(capsys, "--note", str(note), "--approve") == first
    # Other notes or words: his progress is on that subject, so it stays one.
    note.write_text(NOTE + "More.", encoding="utf-8")
    assert _teach(capsys, "--note", str(note), "--goal", "Other")[1] == first[1]
    assert len(live.kinds) == 2


def test_without_approve_the_plan_waits_for_him(
    live: LiveTutor, note: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    code, out = _teach(capsys, "--note", str(note), "--wait", "5")
    assert (code, out["status"], live.kinds) == (0, "draft", ["subject_new"])


def test_a_busy_tutor_gives_75_and_the_same_call_goes_on(
    live: LiveTutor, note: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    live.answers = False
    args = ("--note", str(note), "--approve")
    assert _teach(capsys, *args) == (75, {"status": "waiting", "for": "subject_new"})
    assert _teach(capsys, *args)[0] == 75
    assert live.kinds == ["subject_new"]  # asked once, not once per call


def test_a_request_nobody_answered_for_an_hour_is_sent_again(
    live: LiveTutor,
    note: Path,
    capsys: pytest.CaptureFixture[str],
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    live.answers = False
    monkeypatch.setattr(teach, "FORGET_MS", -1)
    _teach(capsys, "--note", str(note))
    _teach(capsys, "--note", str(note))
    assert live.kinds == ["subject_new", "subject_new"]


def test_a_failed_draft_says_why_and_the_next_call_tries_again(
    live: LiveTutor, note: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    live.fakes.replies = [RequestError("model_error", "Claude is out"), PLAN]
    args = ("--note", str(note), "--wait", "5")
    code, out = _teach(capsys, *args)
    assert (code, out) == (1, {"status": "failed", "error": "Claude is out"})
    code, out = _teach(capsys, *args)
    assert (code, out["subject"]) == (0, "gpu-mvs-teach-me-each-idea")


def test_an_archived_subject_stays_hidden(
    live: LiveTutor, note: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    subject = _teach(capsys, "--note", str(note), "--wait", "5")[1]["subject"]
    live.ctx.log.append(
        [
            {
                "dev": "dev-pc",
                "eid": ulid(T0),
                "k": "subject_archive",
                "s": subject,
                "at": T0,
            }
        ]
    )
    code, out = _teach(capsys, "--note", str(note))
    assert (code, out["status"]) == (1, "failed")
    assert f"subject unarchive {subject}" in out["error"]


@pytest.mark.parametrize(
    ("body", "more", "why"),
    [
        ("Too short.", (), "1500"),
        ("word\n" * 170_000, (), "20 pages"),
        (NOTE, ("--goal", "why " * 500), "2000 characters"),
    ],
)
def test_notes_the_tutor_cannot_take_are_refused_before_sending(
    live: LiveTutor,
    capsys: pytest.CaptureFixture[str],
    body: str,
    more: tuple[str, ...],
    why: str,
) -> None:
    note = live.ctx.subjects.root / "note.md"
    note.write_text(body, encoding="utf-8")
    code, out = _teach(capsys, "--note", str(note), *more)
    assert code == 1
    assert why in out["error"]
    assert live.kinds == []


def test_a_long_note_becomes_pages_the_card_writer_reads_whole() -> None:
    lines = "\n".join(f"Line {n} " + "word " * 98 for n in range(170))
    parts = teach.pages("phd", "long.md", lines)
    assert len(parts) == 3
    assert all(len(text.split()) <= webpages.MAX_WORDS for _, text in parts)
    assert len({url for url, _ in parts}) == 3
    assert "".join(text for _, text in parts).split() == lines.split()


def test_a_missing_note_or_a_tutor_that_is_off_is_said_plainly(
    live: LiveTutor,
    note: Path,
    capsys: pytest.CaptureFixture[str],
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    code, out = _teach(capsys, "--note", "/no/such/file.md")
    assert (code, "file.md" in out["error"]) == (1, True)

    live.code = 502
    code, out = _teach(capsys, "--note", str(note))
    assert (code, "502" in out["error"]) == (1, True)

    def refuse(*_args: object, **_kw: object) -> None:
        msg = "refused"
        raise httpx.ConnectError(msg)

    monkeypatch.setattr(httpx, "post", refuse)
    code, out = _teach(capsys, "--note", str(note))
    assert (code, "tutor.service" in out["error"]) == (1, True)


def test_an_app_name_that_is_no_name_is_refused(
    live: LiveTutor, note: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    code, out = _teach(capsys, "--note", str(note), "--app", "a/b?")
    assert (code, live.kinds) == (1, [])
    assert "--app" in out["error"]
