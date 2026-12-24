# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The signed rows of ``module_state.json``: read the latest, make a new one.

Which rows get written, and when, is :mod:`tutor.curriculum.module_state`.
"""

from __future__ import annotations

from datetime import UTC, datetime
from typing import Any, Final

import earned_time

KIND: Final = "module_state"


def latest(rows: list[object], key: bytes) -> dict[tuple[str, str], bool]:
    """(subject, module) -> ``done`` of its last verified row, in file order.

    What leetcode-guard reads.
    """
    out: dict[tuple[str, str], bool] = {}
    for row in rows:
        if not isinstance(row, dict) or row.get("kind") != KIND:
            continue
        detail = row.get("detail")
        if isinstance(detail, dict) and earned_time.verified(row, key):
            ref = (str(detail.get("subject")), str(detail.get("module")))
            out[ref] = detail.get("done") is True
    return out


def shadowed(rows: list[object], key: bytes, now: float) -> set[tuple[str, str]]:
    """The modules with an unverified row that no later verified row replaces.

    The tutor moves between two PCs, each with its own key. The rows the other PC
    signed never verify here, and leetcode-guard answers "cannot check" until a
    later verified row of the same module is on file. A row from the future is
    left out: a new row could not replace it, and each start would add one.
    """
    good: dict[tuple[str, str], float] = {}
    bad: dict[tuple[str, str], float] = {}
    for row in rows:
        detail = row.get("detail") if isinstance(row, dict) else None
        if not isinstance(row, dict) or not isinstance(detail, dict):
            continue
        at = detail.get("at")
        if row.get("kind") != KIND or not isinstance(at, int | float) or at >= now:
            continue
        ref = (str(detail.get("subject")), str(detail.get("module")))
        side = good if earned_time.verified(row, key) else bad
        side[ref] = max(at, side.get(ref, at))
    return {ref for ref, at in bad.items() if ref not in good or good[ref] <= at}


def signed_row(
    rows: list[object], ref: tuple[str, str], *, done: bool, at: float, key: bytes
) -> dict[str, Any]:
    """The signed row; ``n`` counts every row of ``ref``, verified or not."""
    prefix = f"state:{ref[0]}:{ref[1]}:"
    n = 1 + sum(
        isinstance(r, dict) and str(r.get("entry_id", "")).startswith(prefix)
        for r in rows
    )
    row: dict[str, Any] = {
        "kind": KIND,
        "entry_id": f"{prefix}{n}",
        "day": datetime.fromtimestamp(at, tz=UTC).astimezone().date().isoformat(),
        "detail": {"subject": ref[0], "module": ref[1], "done": done, "at": at},
    }
    row["hmac"] = str(earned_time.entry_signature(row, key))
    return row
