# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The LeetCode problems a module prepares for, from leetcode-guard's files.

Post-mortem prefix-sums: the drafter never saw the unit's problems, so whole
problem families had no card. The guard owns both files:

- ``curriculum.json`` (env ``TUTOR_GUARD_CURRICULUM``, default the guard's
  source checkout): ``claim_order`` and per unit its ``tags`` and the tutor
  ``subject`` / ``modules`` it maps to;
- ``pool_cache.json`` (env ``TUTOR_GUARD_POOL``, default the guard's data
  dir): every problem with ``titleSlug``, ``title``, ``difficulty``,
  ``acRate``, ``paidOnly`` and ``topicTags``.

A problem belongs to the LAST unit in ``claim_order`` sharing a tag with it
(the guard's "latest claiming unit", ``_curriculum.Curriculum``). Only free Easy problems count, most-solved first, at most :data:`MOST`.
A missing or unreadable file gives ``[]``: drafting then runs without a list.
"""

from __future__ import annotations

import json
import logging
import os
from pathlib import Path
from typing import Any, Final

MOST: Final = 60
_logger = logging.getLogger(__name__)


def _path(env: str, default: str) -> Path:
    return Path(os.environ.get(env) or Path.home() / default)


def _read(path: Path) -> object:
    if not path.exists():
        _logger.info("leetcode-guard file %s missing: no problem list", path)
        return None
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as err:
        _logger.warning("leetcode-guard file %s unreadable: %s", path, err)
        return None


def _units(curriculum: object) -> list[dict[str, Any]]:
    """The units in claim order (units missing from it go last)."""
    if not isinstance(curriculum, dict) or not isinstance(
        curriculum.get("units"), list
    ):
        return []
    units = [u for u in curriculum["units"] if isinstance(u, dict)]
    order = [str(u) for u in curriculum.get("claim_order") or []]
    return sorted(
        units,
        key=lambda u: order.index(u["id"]) if u.get("id") in order else len(order),
    )


def _tags(problem: dict[str, Any]) -> set[str]:
    return {
        str(t.get("slug"))
        for t in problem.get("topicTags") or []
        if isinstance(t, dict)
    }


def problems(subject: str, module: str) -> list[dict[str, Any]]:
    """``[{"slug", "title", "tags"}]`` of the Easy problems ``module`` prepares for."""
    units = _units(
        _read(
            _path(
                "TUTOR_GUARD_CURRICULUM",
                "src/leetcode-guard/leetcode_guard/curriculum.json",
            )
        )
    )
    mine = [
        u["id"]
        for u in units
        if (u.get("tutor") or {}).get("subject") == subject
        and module in ((u.get("tutor") or {}).get("modules") or [])
    ]
    if not mine:
        return []
    pool = _read(
        _path("TUTOR_GUARD_POOL", ".local/share/leetcode_guard/pool_cache.json")
    )
    found = pool.get("problems") if isinstance(pool, dict) else None
    if not isinstance(found, list):
        return []
    claims = [(str(u["id"]), set(map(str, u.get("tags") or []))) for u in units]
    out = []
    for p in found:
        if (
            not isinstance(p, dict)
            or p.get("difficulty") != "Easy"
            or p.get("paidOnly")
        ):
            continue
        tags = _tags(p)
        owner = next((uid for uid, want in reversed(claims) if want & tags), None)
        if owner in mine:
            out.append((float(p.get("acRate") or 0), p))
    out.sort(key=lambda x: -x[0])
    return [
        {
            "slug": str(p["titleSlug"]),
            "title": str(p.get("title", "")),
            "tags": sorted(_tags(p)),
        }
        for _, p in out[:MOST]
    ]
