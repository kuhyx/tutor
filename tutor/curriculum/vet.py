# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Drafted cards in, rule-abiding cards out: check, judge, repair, drop.

Every drafted card goes through, in order: the deck's own rules and the
verbatim excerpt check (:func:`one`), the code checks of the card rules
(``quality.problems``, with the card's ``requires`` for the list rule), the
Lean compile of the card's proof on a ``code_check: lean`` subject
(``lean_check``) and the model judge (``quality_judge.judge``).
Cards that fail anything are handed back to the model with what is wrong
(``quality_judge.repair``) at most :data:`REPAIR_ROUNDS` times; a card that
still fails is dropped and reported, never published. A card too tall for a
phone page (``too tall for a phone: <field>``, ``tutor.card_fit``) is
redrafted at most :data:`TALL_REDRAFTS` times, then dropped with a logged
notice. A passing card is never judged twice.
"""

from __future__ import annotations

from dataclasses import dataclass, field
import logging
import re
from typing import TYPE_CHECKING, Final

from tutor import card_fit
from tutor.card_fit import TOO_TALL
from tutor.cards import CardError
from tutor.curriculum import card_rules, card_style, lean_check, quality, quality_judge
from tutor.curriculum.errors import RequestError
from tutor.curriculum.ids import slug
from tutor.curriculum.records import CardRec

if TYPE_CHECKING:
    from tutor.curriculum import wiki
    from tutor.curriculum.context import Context
    from tutor.curriculum.plan_context import Scope
    from tutor.curriculum.records import Module

REPAIR_ROUNDS: Final = 3
TALL_REDRAFTS: Final = 2  # a too-tall card goes back to the model at most twice
_logger = logging.getLogger(__name__)


@dataclass
class Vetted:
    """What a vetting kept (id -> card, in order) and why it dropped the rest."""

    kept: dict[str, CardRec] = field(default_factory=dict)
    dropped: list[str] = field(default_factory=list)
    rounds: int = 0  # repair calls made
    tall: dict[str, int] = field(default_factory=dict)  # key -> times too tall


@dataclass(frozen=True)
class Batch:
    """What one vetting runs against."""

    scope: Scope
    found: list[wiki.Source]
    taken: frozenset[str] = frozenset()  # ids no new card may take
    hard: frozenset[str] = frozenset()  # ids the learner found hard (rule g)
    limit: int = 12
    gated: bool = False  # a LeetCode subject: no bare "What is X?" front
    style: str = ""  # the subject's card_style: the judge and repair read it
    lean: bool = False  # profile code_check "lean": each card's code must compile

    def about(self) -> str:
        """The scope as the judge and repair call see it, the style last."""
        return card_style.add(self.scope.about(), self.style)


DEFINITION: Final = "definition"
"""Gated subjects (post-mortem prefix-sums): a bare "What is X?" front is refused."""
_TERM = r"(an?\s+|the\s+)?[\w\s\-'\"`]{1,40}"
_DEFINITION = re.compile(
    rf"^\s*what\s+(?:(?:is|are)\s+{_TERM}|does\s+{_TERM}\s+(?:mean|stand\s+for))\?\s*$",
    re.IGNORECASE,
)


def definition_front(front: str) -> bool:
    """``front`` asks only for a term's definition ("What is a prefix sum?")."""
    return bool(_DEFINITION.match(front))


def texts(found: list[wiki.Source]) -> str:
    """The numbered source texts, as every drafting and repair call sees them."""
    return "\n\n".join(
        f'<source n="{i}" url="{s.url}">\n{s.text}\n</source>'
        for i, s in enumerate(found, 1)
    )


def as_item(cid: str, rec: CardRec, found: list[wiki.Source]) -> dict[str, object]:
    """A stored card as a drafted item (its source by number; 0: not listed)."""
    urls = [s.url for s in found]
    return {
        "id": cid,
        "front": rec.front,
        "back": rec.back,
        "mnemonic": rec.mnemonic,
        "code": rec.code,
        "source": urls.index(rec.source) + 1 if rec.source in urls else 0,
        "excerpt": rec.excerpt,
        "requires": list(rec.requires),
    }


def one(
    ctx: Context,
    module: Module,
    taken: set[str],
    found: list[wiki.Source],
    item: object,
) -> tuple[str, CardRec] | str:
    """One drafted card checked: ``(id, card)``, or why it was refused."""
    if not isinstance(item, dict):
        return "not an object"
    index = item.get("source")
    if not isinstance(index, int) or not 1 <= index <= len(found):
        return "no such source"
    prefix = module.prefixes[0] if module.prefixes else ""
    base = slug(str(item.get("id") or item.get("front") or ""), fallback="card")
    cid = slug(base if base.startswith(prefix) else prefix + base, taken)
    needs = item.get("requires")
    rec = CardRec(
        module=module.id,
        order=0,
        front=str(item.get("front", "")).strip(),
        back=str(item.get("back", "")).strip(),
        source=found[index - 1].url,
        excerpt=" ".join(str(item.get("excerpt", "")).split()),
        requires=[str(r) for r in needs] if isinstance(needs, list) else [],
        created=ctx.clock(),
        mnemonic=" ".join(str(item.get("mnemonic") or "").split()),
        code=str(item.get("code") or "").rstrip(),  # a skeleton keeps its layout
    )
    try:
        card_rules.as_card(cid, rec, module)
        rec.to_json()  # over the card budget: refused here, not at commit
    except (CardError, RequestError) as err:
        _logger.warning("drafted card refused: %s", err)
        return str(err)
    reason = card_rules.source_problem(ctx, cid, rec)
    return reason or (cid, rec)


def _label(item: object, n: int) -> str:
    """What a refused item is called in a repair prompt and a report."""
    named = item.get("id") if isinstance(item, dict) else None
    return str(named) if named else f"card-{n}"


def _code(rec: CardRec, *, hard: bool, gated: bool = False) -> list[quality.Problem]:
    """What the code checks of the card rules (and the gated rule) find."""
    found = quality.problems(
        rec.front, rec.back, rec.mnemonic, hard=hard, requires=rec.requires
    )
    if gated and definition_front(rec.front):
        why = "a bare definition front; name a cue he can see in a statement or code"
        found.append(quality.Problem(DEFINITION, why))
    return found


def _round(
    ctx: Context, batch: Batch, items: list[object], out: Vetted
) -> dict[str, tuple[object, str]]:
    """Check ``items``; passing cards go to ``out.kept``; returns the failing."""
    failing: dict[str, tuple[object, str]] = {}
    checked: dict[str, tuple[object, CardRec]] = {}
    for n, item in enumerate(items):
        used = {*batch.taken, *out.kept, *checked}
        got = one(ctx, batch.scope.module, used, batch.found, item)
        if isinstance(got, str):
            hint = card_fit.detail(item) if isinstance(item, dict) else ""
            failing[_label(item, n)] = (item, f"{got} ({hint})" if hint else got)
            continue
        cid, rec = got
        broken = _code(rec, hard=cid in batch.hard, gated=batch.gated)
        if broken:
            failing[cid] = (item, quality.describe(broken))
        else:
            checked[cid] = (item, rec)
    if batch.lean and checked:  # before the judge: Lean's error is the repair hint
        refused = lean_check.check({cid: rec.code for cid, (_, rec) in checked.items()})
        for cid, why in refused.items():
            failing[cid] = (checked.pop(cid)[0], why)
    cards = {cid: rec for cid, (_, rec) in checked.items()}
    said = quality_judge.judge(ctx, batch.about(), cards, set(batch.hard))
    for cid, (item, rec) in checked.items():
        if said[cid]:
            failing[cid] = (item, quality.describe(said[cid]))
        else:
            out.kept[cid] = rec
    return failing


def _too_tall(out: Vetted, failing: dict[str, tuple[object, str]]) -> None:
    """Drop from ``failing`` each card too tall once more than it may be."""
    for key, (_, why) in list(failing.items()):
        if TOO_TALL not in why:
            continue
        out.tall[key] = out.tall.get(key, 0) + 1
        if out.tall[key] > TALL_REDRAFTS:
            _logger.warning(
                "card %s dropped: still %s after %d redrafts", key, why, TALL_REDRAFTS
            )
            out.dropped.append(f"{key}: {why}")
            del failing[key]


def vet(ctx: Context, batch: Batch, items: list[object]) -> Vetted:
    """Check ``items`` (drafted cards), repairing failures up to 3 times.

    A ``RequestError`` from the model propagates: nothing half-vetted is
    returned.
    """
    out = Vetted()
    pending = items[: batch.limit]
    while True:
        failing = _round(ctx, batch, pending, out)
        _too_tall(out, failing)
        if not failing or out.rounds == REPAIR_ROUNDS:
            break
        out.rounds += 1
        room = max(batch.limit - len(out.kept), 0)
        pending = quality_judge.repair(ctx, batch.about(), texts(batch.found), failing)[
            :room
        ]
        fixed = {item["fixes"] for item in pending if isinstance(item, dict)}
        out.dropped += [  # the model left it out: an opinion, an unsupported fact
            f"{key}: {why}" for key, (_, why) in failing.items() if key not in fixed
        ]
    out.dropped += [f"{key}: {why}" for key, (_, why) in failing.items()]
    return out
