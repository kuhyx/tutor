# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Independent model calls side by side: one per card instead of one for all.

A draft-tier call that writes or fixes twelve cards thinks about all twelve
in a row (a module's Lean proofs took 15 to 30 minutes in one call); twelve
calls of one card each run at once and take about as long as the slowest
card. :func:`each` runs ``fn`` on every item in threads, at most
:data:`WIDTH` at a time (each call is its own CLI process), and returns the
answers in the items' order. The first failure is raised once all calls have
ended, so no call is left running behind it.
"""

from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from typing import TYPE_CHECKING, Final, TypeVar

if TYPE_CHECKING:
    from collections.abc import Callable, Sequence

WIDTH: Final = 12  # a module's worth of cards in one wave
_In = TypeVar("_In")
_Out = TypeVar("_Out")


def each(fn: Callable[[_In], _Out], items: Sequence[_In]) -> list[_Out]:
    """``[fn(item) for item in items]``, run side by side."""
    if len(items) <= 1:
        return [fn(item) for item in items]
    with ThreadPoolExecutor(max_workers=min(WIDTH, len(items))) as pool:
        futures = [pool.submit(fn, item) for item in items]
    return [future.result() for future in futures]
