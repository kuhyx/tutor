# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``backfill-local``: cards taught through local turns get ``unchecked`` (local)."""

from __future__ import annotations

import json
from typing import TYPE_CHECKING, Any

from tutor import local_backfill
from tutor.curriculum.context import Context
from tutor.curriculum.eventlog import (
    CHECKED,
    FREE,
    LOCAL,
    unchecked_event,
    worker_event,
)

if TYPE_CHECKING:
    from pathlib import Path

    import pytest

START, END = 1_000_000, 2_000_000  # the outage window, unix s
DEV = "dev-1"


def _write(path: Path, rows: list[dict[str, Any]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("".join(json.dumps(r) + "\n" for r in rows), encoding="utf-8")


def _session(root: Path, sid: str, card: str, t: float, **extra: Any) -> None:
    _write(
        root / "sessions" / f"{sid}.jsonl",
        [
            {"type": "start", "subject": "s", "card": card},
            {"type": "tutor", "t": t, "turn": {}, **extra},
        ],
    )


def _world(root: Path) -> Context:
    _write(root / "unavailable.jsonl", [{"start": START, "end": END}])
    ctx = Context(root, clock=lambda: END * 1000 + 5000, device=DEV)
    taught = [
        worker_event("taught", ("s", c), dev=DEV, at=START * 1000 + i)
        for i, c in enumerate(["local", "free", "checked", "before", "claude"])
    ]
    later = [
        unchecked_event(("s", "free"), dev=DEV, at=START * 1000 + 50, src=FREE),
        worker_event(CHECKED, ("s", "checked"), dev=DEV, at=END * 1000 + 10),
    ]
    ctx.log.append(taught + later)
    _session(root, "a", "local", START + 10)
    _session(root, "b", "free", START + 20)
    _session(root, "c", "checked", START + 30)
    _session(root, "d", "before", START - 30)  # Claude still up
    _session(root, "e", "claude", START + 40, backend="claude")
    _session(root, "f", "untaught", START + 50)
    return ctx


def test_only_the_locally_taught_unchecked_card_is_listed(tmp_path: Path) -> None:
    ctx = _world(tmp_path)
    found = local_backfill.candidates(ctx, (START, END))
    assert found == [("s", "local", "a")]


def test_write_marks_it_local_and_a_second_run_adds_nothing(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    ctx = _world(tmp_path)
    monkeypatch.setattr(local_backfill, "data_dir", lambda: tmp_path)
    assert local_backfill.main([], make=lambda _: ctx) == 0
    assert "dry run" in capsys.readouterr().out
    assert not ctx.fold().card("s", "local").unchecked
    assert local_backfill.main(["--write"], make=lambda _: ctx) == 0
    assert ctx.fold().card("s", "local").unchecked
    marks = [e for e in ctx.log.read() if e.get("src") == LOCAL]
    assert [(e["c"], e["k"]) for e in marks] == [("local", "unchecked")]
    assert local_backfill.main(["--write"], make=lambda _: ctx) == 0
    assert len([e for e in ctx.log.read() if e.get("src") == LOCAL]) == 1


def test_no_window_is_an_error(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(local_backfill, "data_dir", lambda: tmp_path)
    ctx = Context(tmp_path, device=DEV)
    assert local_backfill.main([], make=lambda _: ctx) == 1
