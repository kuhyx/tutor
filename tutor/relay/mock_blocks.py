# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The timed sections of a mock: none longer than ``BLOCK_MINUTES``.

The app calls them sections; here ``section`` already names a task's type, so
the timed parts are ``blocks``. Each has its own clock. The clock stands still
between two of them for as long as the sitter likes.
"""

from __future__ import annotations

from typing import Any, Final

type Json = Any

BLOCK_MINUTES: Final = 15
# Minutes one task of a type takes at exam pace; the default hour holds them.
NOMINAL: Final = {"py_mcq": 2, "py_code": 12, "sql": 9}


def split(tasks: list[Json], minutes: int) -> list[Json]:
    """The fewest blocks holding ``minutes``, the tasks shared out by time.

    Longest task first into the least loaded block; blocks and their tasks keep
    paper order, and the minutes left over from the division go to the fullest.
    """
    count = -(-minutes // BLOCK_MINUTES)
    order = [t["id"] for t in tasks]
    cost = {t["id"]: NOMINAL[t["section"]] for t in tasks}
    groups: list[list[str]] = [[] for _ in range(count)]
    for task in sorted(order, key=lambda t: -cost[t]):
        min(groups, key=lambda g: sum(cost[t] for t in g)).append(task)
    for group in groups:
        group.sort(key=order.index)
    groups.sort(key=lambda g: order.index(g[0]))
    base, extra = divmod(minutes, count)
    fullest = sorted(range(count), key=lambda i: -sum(cost[t] for t in groups[i]))
    return [
        {"tasks": group, "minutes": base + (i in fullest[:extra])}
        for i, group in enumerate(groups)
    ]


def begin(mock: Json, index: int, now: float) -> None:
    """Start the clock of block ``index``; ``deadline_ms`` follows it."""
    block = mock["blocks"][index]
    block["started_ms"] = int(now * 1000)
    block["deadline_ms"] = block["started_ms"] + block["minutes"] * 60_000
    mock["deadline_ms"] = block["deadline_ms"]


def current(mock: Json) -> int:
    """The last block whose clock has started."""
    return max(i for i, b in enumerate(mock["blocks"]) if "started_ms" in b)


def deadline(mock: Json, task: str) -> int:
    """``task``'s deadline: its block's (0 while not started), else the paper's."""
    for block in mock.get("blocks", ()):
        if task in block["tasks"]:
            return int(block.get("deadline_ms", 0))
    return int(mock["deadline_ms"])


def advance(mock: Json, index: int, now: float) -> bool:
    """Start block ``index`` if it is next; True when the paper changed.

    A block's clock starts once: asking again for one already started changes
    nothing, so no request can buy more time. A lost reply costs only the time
    until the app asks again. Raises ``ValueError`` for a block that cannot
    start yet.
    """
    running = current(mock)
    if index <= running:
        return False
    if index != running + 1 or index >= len(mock["blocks"]):
        raise ValueError(index)
    begin(mock, index, now)
    return True
