# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A phone's gaps are paid only as far as its monotonic clock goes."""

from __future__ import annotations

from typing import TYPE_CHECKING, Any

import pytest

from tutor.tests.test_carry import at
from tutor.tests.test_phone_take import Lines, World, paid, sid_at, talk

if TYPE_CHECKING:
    from pathlib import Path


@pytest.fixture
def world(tmp_path: Path) -> World:
    return World(tmp_path)


def moved(t0: float, mono: Any, boot: Any = "b1") -> Lines:
    """Three 9 min gaps by the wall clock; ``mono``/``boot`` of the i-th line."""
    lines = talk(t0, 540, 540, 540, end="stop")
    for i, line in enumerate(lines):
        line["mono"] = mono(i) if callable(mono) else mono
        line["boot"] = boot(i) if callable(boot) else boot
    return lines


@pytest.mark.parametrize(
    ("mono", "boot"),
    [
        (float, "b1"),  # the wall clock was moved forward before each reply
        (None, "b1"),  # no monotonic time
        (float("nan"), "b1"),
        (lambda i: i * 1000.0, lambda i: f"b{i}"),  # a new boot each line
        (lambda i: i * 1000.0, ""),
    ],
)
def test_a_gap_the_monotonic_time_lacks_is_not_paid(
    world: World, mono: Any, boot: Any
) -> None:
    t0 = at(24, 10)
    sid, lines = sid_at(t0, "bbbb"), moved(t0, mono, boot)
    for n in (3, 4, len(lines)):  # the line before may be on the disk already
        world.sync(sid, lines[:n], t0 + 4000)
    assert paid() == 0


def test_a_gap_is_paid_as_far_as_the_monotonic_time_goes(world: World) -> None:
    t0 = at(24, 10)
    sid = sid_at(t0, "bbbb")
    lines = moved(t0, lambda i: i * 60.0)  # learner and tutor: 2 min per gap
    for line in lines:
        line["void"] = [0, 0]  # not the phone's to say
    world.sync(sid, lines, t0 + 4000)
    assert paid() == 3
