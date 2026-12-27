# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""One subject's files on the phone, and what of them the PC has not got.

``base`` is the hashes of the parts as the PC last had them from or gave
them to this phone (:mod:`tutor.phone.units`); a change set carries only the
parts whose hash moved, each with its base, so the PC sees whether its own
copy moved too.
"""

from __future__ import annotations

from typing import TYPE_CHECKING, Any, Final

from tutor.curriculum.subject_store import read_json, write_json
from tutor.phone.units import base_hash, card_core, plan_core

if TYPE_CHECKING:
    from pathlib import Path

_EMPTY: Final[dict[str, object]] = {
    "meta": None,
    "plan": None,
    "cards": {},
    "concepts": [],
}
PARTS: Final = tuple(_EMPTY)


def read(where: Path) -> dict[str, Any]:
    """The subject's four files in ``where``."""
    return {p: read_json(where / f"{p}.json", _EMPTY[p]) for p in PARTS}


def shaped(remote: dict[str, object]) -> dict[str, Any] | None:
    """The PC's four units as files (``None``: not a subject's shape)."""
    out = {p: _EMPTY[p] if remote.get(p) is None else remote[p] for p in PARTS}
    meta, plan, cards = out["meta"], out["plan"], out["cards"]
    good = (
        isinstance(meta, dict)
        and isinstance(meta.get("rev"), int)
        and (plan is None or isinstance(plan, dict))
        and isinstance(cards, dict)
        and all(isinstance(c, dict) for c in cards.values())
        and isinstance(out["concepts"], list)
    )
    return out if good else None


def write(where: Path, parts: dict[str, Any]) -> None:
    """Write ``parts`` over the files, ``meta`` (its rev) last."""
    for part in ("plan", "cards", "concepts", "meta"):
        if part != "plan" or parts[part] is not None:
            write_json(where / f"{part}.json", parts[part])


def rev_of(parts: dict[str, Any]) -> int | None:
    """``meta.rev``, or ``None`` when the subject is not here."""
    meta = parts["meta"]
    rev = meta.get("rev") if isinstance(meta, dict) else None
    return rev if isinstance(rev, int) else None


def hashes(parts: dict[str, Any]) -> dict[str, Any]:
    """The base hashes of ``parts``."""
    plan = parts["plan"]
    return {
        "plan": None if plan is None else base_hash(plan_core(plan)),
        "cards": {c: base_hash(card_core(v)) for c, v in parts["cards"].items()},
        "concepts": base_hash(parts["concepts"]),
    }


def body(
    parts: dict[str, Any], base: dict[str, Any], *, new: bool
) -> dict[str, Any] | None:
    """The change set of ``parts`` against ``base`` (``None``: nothing moved)."""
    now = hashes(parts)
    had = base.get("cards") or {}
    cards = {
        cid: {"base": had.get(cid), "card": parts["cards"].get(cid)}
        for cid in sorted({*had, *now["cards"]})
        if had.get(cid) != now["cards"].get(cid)
    }
    plan = None
    if parts["plan"] is not None and now["plan"] != base.get("plan"):
        plan = {"base": base.get("plan"), "plan": parts["plan"]}
    was = base.get("concepts") or base_hash([])
    concepts = parts["concepts"] if now["concepts"] != was else []
    if not (new or cards or plan or concepts):
        return None
    return {
        "new": new,
        "meta": parts["meta"],
        "plan": plan,
        "cards": cards,
        "concepts": concepts,
    }
