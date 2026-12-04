# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""An analysis as terminal text (the dry run's output; CLI output is free text)."""

from __future__ import annotations

from collections import Counter
from typing import TYPE_CHECKING, Any

if TYPE_CHECKING:
    from tutor.postmortem.evidence import Solve

SHORT = {
    "Wrong Answer": "WA",
    "Compile Error": "CE",
    "Time Limit Exceeded": "TLE",
    "Runtime Error": "RE",
    "Output Limit Exceeded": "OLE",
    "Memory Limit Exceeded": "MLE",
}


def _rate(pair: list[int]) -> str:
    done, total = pair
    return f"{done}/{total}" + (f" ({round(100 * done / total)}%)" if total else "")


def _mins(p: dict[str, Any]) -> str:
    mins = "?" if p["minutes"] is None else str(p["minutes"])
    return f"~{mins}" if p.get("estimated") else mins


def _mark(p: dict[str, Any]) -> str:
    if p.get("reuse_of"):
        return f"reuse of {p['reuse_of']}"
    return "one-shot" if p["one_shot"] else "missed"


def _problem(p: dict[str, Any]) -> list[str]:
    mins, mark = _mins(p), _mark(p)
    head = (
        f"  {p['slug']}: {p['phase']}-theory, {p['tries']} tries, {mins} min, "
        f"hints {p['hints']}, {mark}"
    )
    out = [head]
    if p["used"] or p["skipped"]:
        out.append(f"    used {p['used']} skipped {p['skipped']}")
    if p["instead"]:
        out.append(f"    instead: {p['instead']}")
    if p["finding"]:
        out.append(f"    finding: {p['finding']}")
    return out


def _card(c: dict[str, Any]) -> list[str]:
    out = [f"  [{c['change']}] {c['id']}: {c['front']}"]
    if c["new_front"] or c["new_back"]:
        out.append(f"    -> Q: {c['new_front']} A: {c['new_back']}")
    if c["used_by"]:
        out.append(f"    used by one-shot: {', '.join(c['used_by'])}")
    if c["finding"]:
        out.append(f"    {c['finding']}")
    return out


def text(found: dict[str, Any]) -> str:
    """The report as plain lines."""
    shots = found["one_shot"]
    lines = [
        f"post-mortem {found['unit']} ({found['subject']})",
        (
            f"one-shot post-theory {_rate(shots['post'])}; "
            f"pre-theory {_rate(shots['pre'])}"
        ),
        f"problems ({len(found['problems'])}):",
    ]
    for problem in found["problems"]:
        lines += _problem(problem)
    lines.append("cards:")
    for card in found["cards"]:
        lines += _card(card)
    lines.append(f"new cards ({len(found['new_cards'])}):")
    lines += [f"  + Q: {c['front']} A: {c['back']}" for c in found["new_cards"]]
    lessons = found["lessons"]
    lines.append(f"lessons: {len(lessons['fix'])} fix, {len(lessons['keep'])} keep")
    lines += [f"  fix: {f['pattern']}" for f in lessons["fix"]]
    lines += [f"  keep: {k['card']}: {k['opening']}" for k in lessons["keep"]]
    future = sum(len(f.get("cards") or []) for f in found["future"])
    lines.append(f"future modules: {future} proposed cards")
    return "\n".join(lines)


def totals(failed: list[str]) -> str:
    """``82 failed (60 Wrong Answer, ...)`` for a list of failed statuses."""
    found = Counter(failed)
    parts = ", ".join(f"{n} {status}" for status, n in found.most_common())
    return f"{len(failed)} failed" + (f" ({parts})" if parts else "")


def measured(unit: str, solves: list[Solve]) -> str:
    """What code measured, with no model call (``postmortem UNIT --measure``)."""
    lines = [f"measured {unit}: {len(solves)} solve(s)"]
    for post in (False, True):
        mine = [s for s in solves if s.post == post]
        done = [s for s in mine if s.ac_at is not None]
        shots = sum(s.one_shot for s in done)
        name = "post" if post else "pre"
        failed = [x for s in mine for x in s.failed_statuses]
        lines.append(
            f"{name}-theory: one-shot {_rate([shots, len(done)])}; {totals(failed)}"
        )
        for found in mine:
            row = found.row()
            short = [SHORT.get(x, x) for x in found.failed_statuses]
            lines.append(
                f"  {found.slug}: {found.tries} tries, {_mins(row)} min, "
                f"hints {found.hints}, {_mark(row)}; failed: "
                f"{' '.join(short) or 'none'}; failing codes kept: "
                f"{len(found.failed_codes)}"
            )
    return "\n".join(lines)
