# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Per-card model calls run side by side and answer in the cards' order."""

from __future__ import annotations

import threading

import pytest

from tutor.curriculum import fanout


def test_calls_overlap_and_answers_keep_order(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(fanout, "WIDTH", 3)
    # Each call waits until all three are running: serial calls would never meet.
    meet = threading.Barrier(3, timeout=5)

    def call(n: int) -> int:
        meet.wait()
        return n * 10

    assert fanout.each(call, [1, 2, 3]) == [10, 20, 30]


def test_a_failure_is_raised_after_every_call_ended(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(fanout, "WIDTH", 4)
    ended: list[int] = []

    def call(n: int) -> int:
        if n == 1:
            msg = "card 1 failed"
            raise ValueError(msg)
        ended.append(n)
        return n

    with pytest.raises(ValueError, match="card 1 failed"):
        fanout.each(call, [0, 1, 2, 3])
    assert sorted(ended) == [0, 2, 3]


def test_one_item_needs_no_thread() -> None:
    assert fanout.each(lambda n: n + 1, [1]) == [2]
    assert fanout.each(lambda n: n, []) == []
