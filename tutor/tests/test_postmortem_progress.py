# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``postmortems/progress.json``: the running post-mortem's stage, ETA and outcome."""

from __future__ import annotations

import json
import logging
import subprocess
import time
from typing import TYPE_CHECKING, Any

import pytest

from tutor import sources
from tutor.curriculum.context import Context
from tutor.curriculum.errors import CLAUDE_UNAVAILABLE, RequestError
from tutor.postmortem import files, progress, todo, watch
from tutor.postmortem.evidence import Request
from tutor.store import data_dir
from tutor.tests import _pm

if TYPE_CHECKING:
    from pathlib import Path

REQ = Request("u1", "subj", ("m1",), 1000.0, ("a", "b", "c"))


@pytest.fixture
def bubbles(monkeypatch: pytest.MonkeyPatch) -> list[tuple[str, str, str]]:
    sent: list[tuple[str, str, str]] = []
    monkeypatch.setattr(progress, "notify", lambda *a: sent.append(a))
    return sent


def _doc() -> dict[str, Any]:
    return json.loads(files.progress_path().read_text("utf-8"))


def test_a_run_moves_through_its_stages_and_learns_its_duration(
    bubbles: list[tuple[str, str, str]],
) -> None:
    progress.start(REQ, 2, 1000.0)
    doc = _doc()
    assert (doc["state"], doc["stage"], doc["unit"], doc["rev"]) == (
        "running",
        "analysing",
        "u1",
        2,
    )
    assert doc["estimate_s"] == progress.DEFAULT_ESTIMATE_S
    assert bubbles[0][0] == "Post-mortem u1 started"
    assert "3 solves" in bubbles[0][1]
    assert "(11 min)" in bubbles[0][1]
    progress.stage("applying", 1500.0)
    assert (_doc()["stage"], _doc()["stage_at"]) == ("applying", 1500.0)
    progress.finish(
        1600.0, applied={"added": [1, 2], "edited": 3, "x": 9, "untaught": []}
    )
    doc = _doc()
    assert (doc["state"], doc["stage"], doc["finished_at"]) == ("done", None, 1600.0)
    assert doc["durations"] == [600.0]
    assert doc["estimate_s"] == 600.0
    assert doc["summary"] == {"added": 2, "edited": 3, "untaught": 0}
    assert bubbles[1] == (
        "Post-mortem u1 done",
        "2 added, 3 edited. Next modules wait for your approval"
        " (todo: Apply post-mortem u1).",
        "normal",
    )
    progress.start(REQ, 3, 2000.0)
    assert _doc()["estimate_s"] == 600.0  # the next run is estimated from this one


def test_a_failure_keeps_the_estimate_and_notifies_critical(
    bubbles: list[tuple[str, str, str]],
) -> None:
    files.progress_path().parent.mkdir(parents=True)
    files.progress_path().write_text(json.dumps({"durations": [100, 300, "x", -1]}))
    progress.start(REQ, 1, 1000.0)
    assert _doc()["estimate_s"] == 200.0
    progress.finish(5000.0, error="boom " * 100)
    doc = _doc()
    assert (doc["state"], doc["summary"]) == ("failed", None)
    assert doc["durations"] == [100.0, 300.0]  # a failed run says nothing about time
    assert len(doc["error"]) == progress.ERROR_CAP
    assert bubbles[-1][0] == "Post-mortem u1 failed"
    assert bubbles[-1][2] == "critical"


def test_stage_and_finish_ignore_a_file_that_is_not_running(
    bubbles: list[tuple[str, str, str]],
) -> None:
    progress.stage("applying", 1.0)
    progress.finish(2.0)
    assert not files.progress_path().exists()
    progress.start(REQ, 1, 1.0)
    progress.finish(2.0, applied=None)
    progress.finish(3.0)  # already done: no second bubble
    assert [b[0] for b in bubbles] == ["Post-mortem u1 started", "Post-mortem u1 done"]
    assert "no card changes" in bubbles[1][1]


def test_an_unreadable_file_starts_over(
    bubbles: list[tuple[str, str, str]], caplog: pytest.LogCaptureFixture
) -> None:
    files.progress_path().parent.mkdir(parents=True)
    files.progress_path().write_text("{not json")
    with caplog.at_level(logging.WARNING, logger=progress.__name__):
        assert progress.read() == {}
    assert "unreadable" in caplog.text
    files.progress_path().write_text("[1]")
    assert progress.read() == {}
    assert bubbles == []


def test_write_and_notify_failures_are_warnings(
    monkeypatch: pytest.MonkeyPatch, caplog: pytest.LogCaptureFixture
) -> None:
    def broken(*_: object) -> None:
        raise subprocess.TimeoutExpired("notify-send", 10)

    monkeypatch.setattr(progress, "notify", broken)
    files.root().parent.mkdir(parents=True, exist_ok=True)
    files.root().write_text("a file where the dir should be")
    with caplog.at_level(logging.WARNING, logger=progress.__name__):
        progress.start(REQ, 1, 1.0)
    assert "not written" in caplog.text
    assert "notification failed" in caplog.text


def test_notify_send_runs_only_when_switched_on(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    calls: list[list[str]] = []
    monkeypatch.setattr(subprocess, "run", lambda argv, **_: calls.append(argv))
    monkeypatch.delenv(progress.NOTIFY_ENV, raising=False)
    progress.send_desktop("s", "b", "low")
    assert calls == []
    monkeypatch.setenv(progress.NOTIFY_ENV, "on")
    progress.send_desktop("s", "b", "low")
    assert calls == [[progress.NOTIFY_SEND, "-a", "tutor", "-u", "low", "s", "b"]]


def test_the_tick_records_start_stages_and_end(
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
    bubbles: list[tuple[str, str, str]],
) -> None:
    monkeypatch.setattr(sources, "CACHE_DIR", tmp_path / "src-cache")
    monkeypatch.setattr(todo, "flush", lambda: 0)
    ctx = Context(data_dir())
    _pm.unit_subject(ctx)
    late = int(time.time()) + 3600
    for slug in ("p1", "p2", "p3"):
        _pm.history(slug, ("Accepted", late, "code"))
    _pm.write_rows("finish", _pm.guard_row())
    stages: list[str] = []
    real = progress.stage
    monkeypatch.setattr(
        progress, "stage", lambda name, now: (stages.append(name), real(name, now))
    )
    ctx.draft = lambda *_: _pm.reply()
    assert watch.tick(ctx, time.time()) == "done"
    assert stages == ["applying", "saving"]
    assert _doc()["state"] == "done"
    assert _doc()["summary"]["suspended"] == 1
    assert [b[0] for b in bubbles] == [
        "Post-mortem prefix-sums started",
        "Post-mortem prefix-sums done",
    ]


def test_a_failed_tick_records_the_failure(
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
    bubbles: list[tuple[str, str, str]],
) -> None:
    monkeypatch.setattr(sources, "CACHE_DIR", tmp_path / "src-cache")
    monkeypatch.setattr(todo, "flush", lambda: 0)
    monkeypatch.setattr(todo, "queue", lambda *_a, **_k: True)
    ctx = Context(data_dir())
    _pm.unit_subject(ctx)
    late = int(time.time()) + 3600
    for slug in ("p1", "p2", "p3"):
        _pm.history(slug, ("Accepted", late, "code"))
    _pm.write_rows("finish", _pm.guard_row())

    def down(*_: Any) -> Any:
        msg = "network down"
        raise RequestError(CLAUDE_UNAVAILABLE, msg)

    ctx.draft = down
    assert watch.tick(ctx, time.time()) == "failed"
    assert _doc()["state"] == "failed"
    assert "network down" in _doc()["error"]
    assert bubbles[-1][2] == "critical"
