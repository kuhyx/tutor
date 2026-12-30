# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""An approved subject cut into other modules, its cards and history kept.

:func:`build` reads the subject and a shape (:mod:`.reshape_cli`'s plan
file) and returns what to write; it writes nothing. The shape::

    {"notes": "...",
     "profile": {"card_style": "...", "max_cards": 30, "check_rule": "..."},
     "modules": [{"id": "...", "title": "...", "summary": "...",
                  "requires": ["..."], "pins": ["https://..."],
                  "cards": ["<card id>", ...],
                  "style": {"never_name": ["..."]}}, ...]}

``modules`` is the whole new plan in teaching order. ``cards`` names the live
cards that move into the module, after the ones it has already; a card
nobody names stays where it is, and a module that goes must have given all
its cards away. A card id never changes and no card is deleted: the event log
is keyed on them, so what was taught and reviewed stays so. ``profile`` is
laid over ``profile.json``; ``style`` becomes the module's ``module_style``
(``card_style.py``) and ``pins`` its ``pinned.json`` pages.

``extra``: the cards a drafted copy of the subject added (its own reshape,
then ``cardgen``), by module; each is checked against its source again.

Statuses follow from the cards alone. A module the copy settled opens its
cards when it unlocks (``rules.advance_statuses``, run here); one with some
old cards still to be drafted is ``generating`` (the live worker drafts it
and settles it); one with none is ``locked``, drafted just in time.
"""

from __future__ import annotations

from dataclasses import dataclass, field, replace
from typing import TYPE_CHECKING, Any, Final

from tutor.cards import CardError
from tutor.curriculum import card_rules, rules
from tutor.curriculum.records import Module, Plan, bad
from tutor.curriculum.subject_store import plan_json
from tutor.curriculum.webpages import pinned

if TYPE_CHECKING:
    from tutor.curriculum.context import Context
    from tutor.curriculum.records import CardRec

_SETTLED: Final = frozenset({"locked", "ready", "mastered"})


@dataclass
class Drafted:
    """What a drafted copy adds: its new cards and the modules it finished."""

    cards: dict[str, CardRec] = field(default_factory=dict)
    done: frozenset[str] = frozenset()


@dataclass
class Shaped:
    """What :mod:`.reshape_cli` writes."""

    plan: Plan
    cards: dict[str, CardRec]
    profile: dict[str, Any]
    pins: dict[str, list[str]]
    moved: list[str]
    new: list[str]


def drafted(copy: Context, subject: str, live: dict[str, CardRec]) -> Drafted:
    """The cards and finished modules of the copy's ``subject``."""
    plan = copy.subjects.plan(subject)
    found = copy.subjects.cards(subject)
    if plan is None:
        msg = f"the copy has no plan for {subject}"
        raise bad(msg)
    new = {cid: rec for cid, rec in found.items() if cid not in live}
    with_new = {rec.module for rec in new.values()}
    done = {m.id for m in plan.modules if m.status in _SETTLED and m.id in with_new}
    return Drafted(new, frozenset(done))


def _rows(shape: dict[str, Any]) -> list[dict[str, Any]]:
    rows = shape.get("modules")
    if not isinstance(rows, list) or not rows:
        msg = "the plan file needs a modules list"
        raise bad(msg)
    ids = [r.get("id") if isinstance(r, dict) else None for r in rows]
    if len(set(ids)) != len(ids):
        msg = "a module id is in the plan file twice"
        raise bad(msg)
    return rows


def _modules(rows: list[dict[str, Any]]) -> list[Module]:
    """The new modules; each ``requires`` names an earlier one."""
    out: list[Module] = []
    for row in rows:
        module = Module.from_json(row, client=True)
        late = set(module.requires) - {m.id for m in out}
        if late:
            msg = f"{module.id} requires {sorted(late)}, not an earlier module"
            raise bad(msg)
        out.append(module)
    return out


def _homes(
    rows: list[dict[str, Any]], live: dict[str, CardRec]
) -> dict[str, tuple[str, int]]:
    """Card id -> (its new module, its place there); every live card has one."""
    named: dict[str, tuple[str, int]] = {}
    for row in rows:
        for cid in row.get("cards") or []:
            if cid not in live or cid in named:
                why = "listed twice" if cid in named else "not a card of the subject"
                msg = f"{row['id']}: {cid} is {why}"
                raise bad(msg)
            named[cid] = (row["id"], len(named))
    kept = {row["id"] for row in rows}
    lost = [c for c, r in live.items() if c not in named and r.module not in kept]
    if lost:
        msg = f"cards of a module that goes, moved nowhere: {', '.join(lost)}"
        raise bad(msg)
    return named


def _place(
    live: dict[str, CardRec],
    homes: dict[str, tuple[str, int]],
    new: dict[str, CardRec],
) -> dict[str, CardRec]:
    """All cards in their modules: the ones there, the moved, then the new."""
    stay = [c for c in live if c not in homes or homes[c][0] == live[c].module]
    come = sorted((c for c in homes if c not in stay), key=lambda c: homes[c][1])
    count: dict[str, int] = {}
    out: dict[str, CardRec] = {}
    for cid in [*sorted(stay, key=lambda c: live[c].order), *come, *new]:
        rec = live.get(cid) or new[cid]
        home = homes[cid][0] if cid in homes else rec.module
        count[home] = count.get(home, 0) + 1
        out[cid] = replace(rec, module=home, order=count[home])
    return out


def _check(ctx: Context, plan: Plan, cards: dict[str, CardRec], new: list[str]) -> None:
    """The deck's rules on every card, the excerpt check on the new ones."""
    try:
        card_rules.check_set(cards, {m.id: m for m in plan.modules}, new)
    except (CardError, KeyError) as err:
        msg = f"the new shape breaks a card rule: {err}"
        raise bad(msg) from err
    for cid in new:
        why = card_rules.source_problem(ctx, cid, cards[cid])
        if why:
            msg = f"{cid}: {why}"
            raise bad(msg)


def _settle(
    ctx: Context,
    subject: str,
    plan: Plan,
    cards: dict[str, CardRec],
    done: frozenset[str],
) -> None:
    """Every module's status and card count, then the unlocks they allow."""
    for module in plan.modules:
        mine = [c for c in cards.values() if c.module == module.id and not c.suspended]
        module.cards = len(mine)
        module.pregenerated = bool(mine)
        module.status = "locked" if module.id in done or not mine else "generating"
    view, fold = rules.View(subject, plan, cards), ctx.fold()
    rules.advance_statuses(view, fold)  # opens what is unlocked
    rules.advance_statuses(view, fold)  # masters what is all reviewed


def _profile(
    old: dict[str, Any] | None, shape: dict[str, Any], rows: list[dict[str, Any]]
) -> dict[str, Any]:
    styles = {r["id"]: r["style"] for r in rows if isinstance(r.get("style"), dict)}
    laid = dict(old or {}) | (shape.get("profile") or {})
    return laid | {"module_style": styles}


def build(
    ctx: Context, subject: str, shape: dict[str, Any], extra: Drafted | None = None
) -> Shaped:
    """The reshaped subject; ``bad_request`` names what is wrong with the shape."""
    old, live = ctx.subjects.plan(subject), ctx.subjects.cards(subject)
    if old is None or old.status != "approved":
        msg = f"{subject} has no approved plan"
        raise bad(msg)
    busy = [m.id for m in old.modules if m.status == "generating"]
    if busy:
        msg = f"cards are being drafted for {', '.join(busy)}; run it again after"
        raise bad(msg)
    extra = extra or Drafted()
    rows = _rows(shape)
    modules, homes = _modules(rows), _homes(rows, live)
    cards = _place(live, homes, extra.cards)
    notes = str(shape.get("notes") or old.notes)
    plan = Plan(old.rev + 1, "approved", notes, modules, old.history)
    _check(ctx, plan, cards, list(extra.cards))
    _settle(ctx, subject, plan, cards, extra.done)
    plan_json(plan)  # the byte cap, before anything is written
    return Shaped(
        plan,
        cards,
        _profile(ctx.subjects.profile_raw(subject), shape, rows),
        {r["id"]: list(pinned(" ".join(r["pins"]))) for r in rows if r.get("pins")},
        [c for c in live if cards[c].module != live[c].module],
        list(extra.cards),
    )
