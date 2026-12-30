# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Merge whole subjects into one new subject (``python -m tutor merge-subjects``).

:func:`build` is pure: the sources' parts in, the merged subject's parts out.
Modules are concatenated in source creation order (``meta.created``), each
with its id, ``requires``, status, flags and cards unchanged. That is the
plan one approval of those modules reaches by itself: every module without
``requires`` is open (``DOCS-contract-curriculum.md`` §6 unlocks it on
approve) and the rest stay ``locked`` until their own ``requires`` are
mastered. Making only the first module ``ready`` is no fixed point: the next
fold would unlock the others again and draft their cards a second time. The
module gate (§6) already teaches the open modules one after the other in
plan order. Card ids, interrogation paths and concepts are kept, so nothing
keyed on an id moves (CLAUDE.md "Ids are stable").

Each module keeps the pages its own subject was pinned to (``pinned.json``,
``webpages.module_pins``): one goal cannot hold six subjects' URLs. The
profiles' differing slots are joined (domain, background, concepts) or take
the generic wording of a new profile (the rest). ``merge_cli`` refuses
subjects with any history and does the writing; this module only builds.
A module that ``needs`` another source needs that source's own modules after the
merge (``absorb.link``), and that source comes first (:func:`ordered`).
Merging into one of the sources, history and all: :mod:`tutor.curriculum.absorb`.

``subject_merges.json`` in the data dir maps every merged-away id to the
subject that took it in (:func:`resolve`): the worker points Home's stale
pick at it (``relay.curriculum_sync``).
"""

from __future__ import annotations

from dataclasses import dataclass, field, replace
import json
import time
from typing import TYPE_CHECKING, Any, Final

from tutor.curriculum import absorb, profiles, webpages
from tutor.curriculum.ids import valid_id
from tutor.curriculum.records import MAX_NOTES, CardRec, Meta, Plan, bad
from tutor.curriculum.subject_store import (
    SubjectStore,
    meta_json,
    plan_json,
    read_json,
    write_json,
)

if TYPE_CHECKING:
    from pathlib import Path

MAP_FILE: Final = "subject_merges.json"  # merged-away id -> the subject now
PATHS_FILE: Final = "paths.json"
COVERAGE_FILE: Final = "coverage.json"  # module id -> its report (``coverage``)
# Every file a subject dir may hold; anything else refuses the merge.
FILES: Final = frozenset(
    {
        "meta.json",
        "plan.json",
        "cards.json",
        "concepts.json",
        "profile.json",
        PATHS_FILE,
        COVERAGE_FILE,
        webpages.PINS_FILE,
    }
)
JOINED: Final = {"domain": "; ", "background": "; ", "concepts": ", "}
_HOPS: Final = 8  # a chain of merges longer than this is a loop
MIN_SOURCES: Final = 2


@dataclass(frozen=True)
class Part:  # pylint: disable=too-many-instance-attributes  # a subject's files
    """One source subject, as read from its files."""

    subject: str
    meta: Meta
    plan: Plan
    cards: dict[str, CardRec]
    concepts: list[dict[str, Any]]
    profile: profiles.Profile
    paths: dict[str, Any]
    pins: dict[str, list[str]]
    coverage: dict[str, Any] = field(default_factory=dict)


@dataclass(frozen=True)
class Merged:  # pylint: disable=too-many-instance-attributes  # a subject's files
    """The merged subject's parts."""

    subject: str
    meta: Meta
    plan: Plan
    cards: dict[str, CardRec]
    concepts: list[dict[str, Any]]
    profile: profiles.Profile
    paths: dict[str, Any]
    pins: dict[str, list[str]]
    coverage: dict[str, Any] = field(default_factory=dict)

    def files(self) -> dict[str, object]:
        """File name -> JSON, ``meta.json`` last (the commit point)."""
        out: dict[str, object] = {
            "plan.json": plan_json(self.plan),
            "cards.json": {cid: self.cards[cid].to_json() for cid in _card_order(self)},
            "concepts.json": self.concepts,
            "profile.json": self.profile.to_json(),
            PATHS_FILE: self.paths,
        }
        if self.pins:
            out[webpages.PINS_FILE] = self.pins
        if self.coverage:
            out[COVERAGE_FILE] = self.coverage
        out["meta.json"] = meta_json(self.meta)
        return out


def _card_order(merged: Merged) -> list[str]:
    """Card ids by (module position in the plan, ``order``), as ``cards.json``."""
    rank = {m.id: i for i, m in enumerate(merged.plan.modules)}
    cards = merged.cards
    last = len(rank)  # a card of no module (never written so) goes last
    return sorted(
        cards, key=lambda c: (rank.get(cards[c].module, last), cards[c].order)
    )


def _dict(raw: object) -> dict[str, Any]:
    return raw if isinstance(raw, dict) else {}


def read(store: SubjectStore, subject: str) -> Part:
    """``subject``'s files; ``bad_request`` when one cannot be merged."""
    meta = store.need_meta(subject)
    plan = store.plan(subject)
    if plan is None:
        msg = f"{subject} has no plan yet"
        raise bad(msg)
    where = store.dir(subject)
    extra = sorted(p.name for p in where.iterdir() if p.name not in FILES)
    if extra:
        msg = f"{subject} holds files merge does not know: {extra}"
        raise bad(msg)
    raw = store.profile_raw(subject)
    try:
        profile = (
            profiles.Profile.from_json(raw) if raw else profiles.generated(subject, {})
        )
    except ValueError as err:
        msg = f"{subject}: {err}"
        raise bad(msg) from err
    pins = {
        k: list(v)
        for k, v in _dict(read_json(where / webpages.PINS_FILE, {})).items()
        if isinstance(v, list)
    }
    return Part(
        subject,
        meta,
        plan,
        store.cards(subject),
        store.concepts(subject),
        profile,
        _dict(read_json(where / PATHS_FILE, {})),
        pins,
        _dict(read_json(where / COVERAGE_FILE, {})),
    )


def _check(parts: list[Part]) -> None:
    """Only whole, settled subjects with distinct module and card ids."""
    if len({p.subject for p in parts}) < MIN_SOURCES:
        msg = "merge needs at least two different subjects"
        raise bad(msg)
    modules: set[str] = set()
    cards: set[str] = set()
    for part in parts:
        if part.meta.status != "active" or part.plan.status != "approved":
            msg = (
                f"{part.subject} is {part.meta.status} with a {part.plan.status} "
                "plan; only active subjects with an approved plan merge"
            )
            raise bad(msg)
        for module in part.plan.modules:
            if module.status == "generating":
                msg = f"{part.subject}/{module.id} is generating; wait for its cards"
                raise bad(msg)
            if module.id in modules:
                msg = f"module id {module.id!r} is in two subjects"
                raise bad(msg)
            modules.add(module.id)
        twice = sorted(cards & set(part.cards))
        if twice:
            msg = f"card ids {twice} are in two subjects"
            raise bad(msg)
        cards |= set(part.cards)


def ordered(parts: list[Part]) -> list[Part]:
    """The sources in creation order (``meta.created``, then id).

    One that another source ``needs`` goes before it: plan order is teaching
    order. Two that need each other stay in creation order.
    """
    left = sorted(parts, key=lambda p: (p.meta.created, p.subject))
    needs = {
        p.subject: {r.partition("/")[0] for m in p.plan.modules for r in m.needs}
        for p in left
    }
    out: list[Part] = []
    while left:
        names = {p.subject for p in left}
        free = (p for p in left if not (needs[p.subject] & names) - {p.subject})
        part = next(free, left[0])
        out.append(part)
        left = [p for p in left if p.subject != part.subject]
    return out


def default_goal(title: str, parts: list[Part]) -> str:
    """``<title>: <each source's title>; ...`` (no URL: ``pinned.json`` has them)."""
    return f"{title}: " + "; ".join(p.meta.title for p in ordered(parts))


def _notes(parts: list[Part], now_ms: int) -> str:
    """Why this order, in :data:`MAX_NOTES` (the sources' own notes: backup)."""
    day = time.strftime("%Y-%m-%d", time.localtime(now_ms / 1000))
    head = f"Merged on {day} from {len(parts)} subjects, each in its own order: "
    text = head + "; ".join(f"{p.meta.title} ({len(p.plan.modules)})" for p in parts)
    return text if len(text) <= MAX_NOTES else text[: MAX_NOTES - 3] + "..."


def _profile(subject: str, parts: list[Part]) -> profiles.Profile:
    """Equal slots kept; differing ones joined (:data:`JOINED`) or generic."""
    diagrams = any(p.profile.diagrams for p in parts)
    generic = profiles.generated(subject, {"electrical": diagrams}).slots
    slots = {}
    for name in profiles.SLOTS:
        values = list(dict.fromkeys(p.profile.slots[name] for p in parts))
        if len(values) == 1:
            slots[name] = values[0]
        elif name in JOINED:
            slots[name] = JOINED[name].join(v for v in values if v)[: profiles.MAX_SLOT]
        else:
            slots[name] = generic[name]
    return profiles.Profile(subject=subject, diagrams=diagrams, slots=slots)


def _pins(part: Part) -> dict[str, list[str]]:
    """Each of ``part``'s modules -> its pinned pages (its own file, else the goal)."""
    urls = webpages.pinned(part.meta.goal)
    out = {}
    for module in part.plan.modules:
        own = part.pins.get(module.id) or urls
        if own:
            out[module.id] = list(own)
    return out


def build(into: str, title: str, goal: str, parts: list[Part], now_ms: int) -> Merged:
    """The merged subject ``into``; ``bad_request`` when it cannot be built."""
    if not valid_id(into):
        msg = f"bad subject id {into!r}"
        raise bad(msg)
    _check(parts)
    if webpages.pinned(goal):
        msg = "the goal must name no URL: each module keeps its pages in pinned.json"
        raise bad(msg)
    parts = absorb.link(ordered(parts), into)
    modules = [replace(m) for p in parts for m in p.plan.modules]
    plan = Plan(rev=1, status="approved", notes=_notes(parts, now_ms), modules=modules)
    meta = Meta(
        title=title,
        goal=goal,
        status="active",
        created=parts[0].meta.created,
        plan_rev=plan.rev,
        rev=1,
        origin="generated",
    )
    # Validated (and stripped) as a stored subject is: sizes, the plan's byte cap.
    meta = Meta.from_json(meta_json(meta))
    Plan.from_json(plan_json(plan))
    cards = {cid: replace(c) for p in parts for cid, c in p.cards.items()}
    concepts = sorted(
        (c for p in parts for c in p.concepts),
        key=lambda c: c.get("at") if isinstance(c.get("at"), int) else 0,
    )
    return Merged(
        subject=into,
        meta=meta,
        plan=plan,
        cards=cards,
        concepts=concepts,
        profile=_profile(into, parts),
        paths={k: v for p in parts for k, v in p.paths.items()},
        pins={k: v for p in parts for k, v in _pins(p).items()},
        coverage={k: v for p in parts for k, v in p.coverage.items()},
    )


def survive(merged: Merged, survivor: Part) -> Merged:
    """``merged`` as the next revision of ``survivor``, whose id it has."""
    plan = replace(
        merged.plan, rev=survivor.plan.rev + 1, history=survivor.plan.history
    )
    meta = replace(
        survivor.meta,
        title=merged.meta.title,
        goal=merged.meta.goal,
        plan_rev=plan.rev,
        rev=survivor.meta.rev + 1,
    )
    plan_json(plan)  # the byte cap, now with the history
    return replace(merged, plan=plan, meta=meta)


def write(merged: Merged, where: Path) -> None:
    """Every file of ``merged`` into the directory ``where`` (meta last)."""
    for name, data in merged.files().items():
        write_json(where / name, data)


def redirects(root: Path) -> dict[str, str]:
    """``subject_merges.json``: merged-away id -> the subject that took it in."""
    raw = read_json(root / MAP_FILE, {})
    return {
        k: v
        for k, v in _dict(raw).items()
        if valid_id(k) and isinstance(v, str) and valid_id(v)
    }


def resolve(root: Path, subject: str) -> str:
    """``subject``, or the subject it was merged into (followed to the end)."""
    found = redirects(root)
    for _ in range(_HOPS):
        if subject not in found:
            break
        subject = found[subject]
    return subject


def remember(root: Path, sources: list[str], into: str) -> dict[str, str]:
    """Record ``sources`` -> ``into``; earlier entries naming a source follow on."""
    found = redirects(root)
    out = {k: into if v in sources else v for k, v in found.items()}
    out.update(dict.fromkeys(sources, into))
    write_json(root / MAP_FILE, dict(sorted(out.items())))
    return out


def _size(data: object) -> int:
    return len(json.dumps(data, ensure_ascii=False).encode())


def summary(merged: Merged, parts: list[Part]) -> list[str]:
    """The dry run's lines: what the merged subject will hold."""
    lines = [
        f"merged subject {merged.subject!r}: {merged.meta.title!r}",
        f"  goal: {merged.meta.goal}",
        f"  notes: {merged.plan.notes}",
        (
            f"  {len(merged.plan.modules)} modules, {len(merged.cards)} cards, "
            f"{len(merged.paths)} paths, {len(merged.concepts)} concepts, "
            f"{len(merged.pins)} modules pinned, plan "
            f"{_size(plan_json(merged.plan))} bytes"
        ),
    ]
    for part in ordered(parts):
        lines.append(f"  from {part.subject} ({part.meta.title!r}):")
        for module in part.plan.modules:
            count = sum(c.module == module.id for c in part.cards.values())
            needs = f" requires {module.requires}" if module.requires else ""
            lines.append(f"    {module.id}: {module.status}, {count} cards{needs}")
    profile = merged.profile.slots
    lines.append(f"  profile domain: {profile['domain']}")
    return lines
