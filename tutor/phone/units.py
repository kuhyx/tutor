# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The hashes both sides compare: what the phone last got from the PC.

The phone sends ``base`` with every plan and card it changed; the PC's take-in
(``relay.phone_intake``) hashes its own copy the same way and so sees whether
it moved meanwhile. Fields each side works out for itself are left out.
"""

from __future__ import annotations

import hashlib
import json
from typing import Any, Final

# A module's state: each device's fold works it out from the same event log.
_DERIVED: Final = (
    "status",
    "recall",
    "cards",
    "waiting",
    "error",
    "error_kind",
    "pregenerated",
    "teachable",
)


def canonical(value: object) -> str:
    """``value`` as the one JSON text both sides hash."""
    return json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(",", ":"))


def base_hash(value: object) -> str:
    """The sha256 (hex) of ``value``'s canonical JSON."""
    return hashlib.sha256(canonical(value).encode()).hexdigest()


def _bare(value: object) -> object:
    """``value`` without the nulls and empty lists or objects RTDB drops."""
    if isinstance(value, list):
        return [_bare(v) for v in value]
    if not isinstance(value, dict):
        return value
    kept = {k: _bare(v) for k, v in value.items()}
    return {k: v for k, v in kept.items() if v not in (None, [], {})}


def plan_core(plan: dict[str, Any]) -> object:
    """``plan`` (its JSON) without its rev and the fields a device derives."""
    out = {k: v for k, v in plan.items() if k != "rev"}
    out["modules"] = [
        {k: v for k, v in module.items() if k not in _DERIVED}
        for module in plan.get("modules") or []
    ]
    return _bare(out)


def card_core(card: dict[str, Any]) -> object:
    """``card`` (its JSON) without its rev and unset fields."""
    return _bare({k: v for k, v in card.items() if k != "rev"})
