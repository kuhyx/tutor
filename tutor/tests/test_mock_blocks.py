# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A mock sat in sections of at most 15 minutes (``blocks``)."""

from __future__ import annotations

from typing import Any

import pytest

from tutor.relay import mock_blocks, mock_protocol, mock_store
from tutor.relay.errors import RequestError
from tutor.tests import _mock_support
from tutor.tests._mock_support import NOW, FakeSd, call, install, model, needs_bwrap
from tutor.tests.test_relay_mock import _questions

PAPER = [
    *({"id": f"mq{n}", "section": "py_mcq"} for n in range(1, 11)),
    {"id": "pc1", "section": "py_code"},
    *({"id": f"s{n}", "section": "sql"} for n in range(1, 4)),
]
ALL_TOTALS = range(mock_protocol.MIN_MINUTES, mock_protocol.MAX_MINUTES + 1)


def test_no_section_and_no_task_goes_over_the_limit() -> None:
    assert mock_blocks.BLOCK_MINUTES == 15
    sections = {t["id"]: t["section"] for t in PAPER}
    nominal = sum(mock_blocks.NOMINAL[t["section"]] for t in PAPER)
    for total in ALL_TOTALS:
        blocks = mock_blocks.split(PAPER, total)
        minutes = [b["minutes"] for b in blocks]
        assert len(blocks) == -(-total // 15), total
        assert sum(minutes) == total
        assert max(minutes) <= 15
        assert max(minutes) - min(minutes) <= 1
        assert sorted(t for b in blocks for t in b["tasks"]) == sorted(sections)
        pace = min(1, total / nominal)
        for block in blocks:
            assert block["tasks"], total
            for task in block["tasks"]:
                need = mock_blocks.NOMINAL[sections[task]] * pace
                assert need <= block["minutes"], (total, task)
    assert max(mock_blocks.NOMINAL.values()) <= 15


def test_the_default_hour_is_four_sections_each_doable_in_time() -> None:
    blocks = mock_blocks.split(PAPER, 60)
    assert [b["minutes"] for b in blocks] == [15, 15, 15, 15]
    cost = {t["id"]: mock_blocks.NOMINAL[t["section"]] for t in PAPER}
    assert all(sum(cost[t] for t in b["tasks"]) <= 15 for b in blocks)
    assert blocks[0]["tasks"][0] == "mq1"


@pytest.fixture
def sd(monkeypatch: pytest.MonkeyPatch) -> FakeSd:
    fake = install(monkeypatch)
    model(monkeypatch, _questions())
    return fake


def _at(monkeypatch: pytest.MonkeyPatch, seconds: float) -> None:
    monkeypatch.setattr(_mock_support, "NOW", NOW + seconds)


def _start(**more: Any) -> dict[str, Any]:
    return call({"op": "start", "blocks": True, **more})


def _answer(paper: dict[str, Any], task: str, ts: float) -> bool:
    body = {"op": "answer", "mock_id": paper["mock_id"], "task": task}
    got = call({**body, "answer": "1", "ts": int((NOW + ts) * 1000)})
    return bool(got["late"])


def _next(paper: dict[str, Any], block: int) -> dict[str, Any]:
    return call({"op": "next", "mock_id": paper["mock_id"], "block": block})


@needs_bwrap
def test_only_the_first_section_runs_at_start(sd: FakeSd) -> None:
    paper = _start()
    first, *rest = paper["blocks"]
    assert first["started_ms"] == paper["started_ms"]
    assert first["deadline_ms"] == paper["started_ms"] + 15 * 60_000
    assert paper["deadline_ms"] == first["deadline_ms"]
    assert [sorted(b) for b in rest] == [["minutes", "tasks"]] * 3


@needs_bwrap
def test_an_answer_is_judged_by_its_own_sections_clock(
    sd: FakeSd, monkeypatch: pytest.MonkeyPatch
) -> None:
    paper = _start()
    first, second = (b["tasks"][0] for b in paper["blocks"][:2])
    assert not _answer(paper, first, 15 * 60 + 89)
    assert _answer(paper, first, 15 * 60 + 91)
    assert _answer(paper, second, 60)  # not started yet
    day = 86_400
    _at(monkeypatch, day)
    later = _next(paper, 1)
    assert later["blocks"][1]["deadline_ms"] == int((NOW + day + 900) * 1000)
    assert later["deadline_ms"] == later["blocks"][1]["deadline_ms"]
    assert not _answer(paper, second, day + 10)
    assert _answer(paper, second, day + 991)
    # One tapped in time in section 1 and replayed from the offline queue.
    assert not _answer(paper, first, 14 * 60)
    assert _answer(paper, first, day + 10)
    assert later["answers"] == {first: "1"}


@needs_bwrap
def test_asking_again_never_gives_a_section_more_time(
    sd: FakeSd, monkeypatch: pytest.MonkeyPatch
) -> None:
    paper = _start()
    # The first section: asked for again with nothing answered.
    _at(monkeypatch, 600)
    assert _next(paper, 0)["blocks"] == paper["blocks"]
    _at(monkeypatch, 1000)
    second = _next(paper, 1)["blocks"][1]
    # A reply lost and asked for again: the same section, the same deadline.
    _at(monkeypatch, 1005)
    assert _next(paper, 1)["blocks"][1] == second
    # Its tasks read, none answered, long after its clock ran out.
    _at(monkeypatch, 3000)
    again = _next(paper, 1)
    assert again["blocks"][1] == second
    assert again["deadline_ms"] == second["deadline_ms"]
    assert _answer(paper, second["tasks"][0], 3000)
    with pytest.raises(RequestError):
        _next(paper, 3)


@needs_bwrap
def test_the_result_covers_every_section_and_next_then_changes_nothing(
    sd: FakeSd,
) -> None:
    paper = _start()
    result = call({"op": "finish", "mock_id": paper["mock_id"]})
    assert result["total"] == 14
    done = _next(paper, 1)
    assert done["result"] == result
    assert "started_ms" not in done["blocks"][1]


@needs_bwrap
def test_an_old_app_keeps_one_clock_and_loses_no_answer(sd: FakeSd) -> None:
    paper = call({"op": "start"})
    assert "blocks" not in paper
    assert paper["deadline_ms"] - paper["started_ms"] == 60 * 60_000
    assert not _answer(paper, paper["tasks"][-1]["id"], 59 * 60)
    with pytest.raises(RequestError):
        _next(paper, 1)


@needs_bwrap
def test_a_prebuilt_paper_gets_its_sections_when_it_starts(
    sd: FakeSd, monkeypatch: pytest.MonkeyPatch
) -> None:
    ready = mock_store.load(call({"op": "start"})["mock_id"])
    monkeypatch.setattr("tutor.relay.mock_pool.take", lambda: ready)
    paper = _start(minutes=30)
    assert [b["minutes"] for b in paper["blocks"]] == [15, 15]
    assert paper["deadline_ms"] == paper["started_ms"] + 15 * 60_000


@pytest.mark.parametrize(
    "bad", [{"blocks": 1}, {"block": -1}, {"block": 12}, {"block": True}]
)
def test_bad_section_fields_are_refused(bad: dict[str, Any]) -> None:
    with pytest.raises(RequestError):
        call({"op": "next", "mock_id": "0" * 12, **bad})
