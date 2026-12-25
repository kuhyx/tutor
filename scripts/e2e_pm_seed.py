#!/usr/bin/env python3
# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Flow F32's guard-side fixtures: the first lock run and kuhy's mirrored code."""

from __future__ import annotations

import shutil

import e2e_pm_reply as canned
from e2e_pm_world import LIVE_HISTORY, Case


def seed(case: Case) -> str:
    """The guard's first lock run (it creates the ledger, never arms)."""
    code, out = case.guard("lock")
    return f"exit {code}\n{out[-1500:]}"


def copy_history(case: Case) -> list[str]:
    """Kuhy's mirrored code of the four solves, copied read-only."""
    for slug in canned.SLUGS:
        shutil.copyfile(
            LIVE_HISTORY / f"{slug}.json",
            case.guard_data / "history" / f"{slug}.json",
        )
    return list(canned.SLUGS)
