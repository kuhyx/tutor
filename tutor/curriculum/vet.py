# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Drafted cards in, rule-abiding cards out: check, judge, repair, drop.

Every drafted card goes through, in order: the deck's own rules and the
verbatim excerpt check (:func:`one`), the code checks of the card rules
(``quality.problems``, with the card's ``requires`` for the list rule), the
Lean compile of the card's proof on a ``code_check: lean`` subject
(``lean_check``) and the model judge (``quality_judge.judge``).
Cards that fail anything are handed back to the model with what is wrong
(``quality_judge.repair``) at most :data:`REPAIR_ROUNDS` times; a card that
still fails is dropped and reported, never published. Every card runs
these steps on its own, side by side (``fanout``): one judge call and one
Lean check per card, so a card that needs repairs never holds up the
rest. A card too tall for a phone page (``too tall for a phone: <field>``,
``tutor.card_fit``) is redrafted at most :data:`TALL_REDRAFTS` times, then
dropped with a logged notice. A passing card is never judged twice.
"""

from __future__ import annotations

from dataclasses import dataclass, field
import logging
import re
import threading
from typing import TYPE_CHECKING, Final

from tutor import card_fit
from tutor.card_fit import TOO_TALL
from tutor.cards import CardError
from tutor.curriculum import (
    card_rules,
    card_style,
    fanout,
    lean_check,
    quality,
    quality_judge,
)
from tutor.curriculum.errors import RequestError
from tutor.curriculum.ids import slug
from tutor.curriculum.records import CardRec

if TYPE_CHECKING:
    from collections.abc import Callable, Sequence

    from tutor.curriculum import wiki
    from tutor.curriculum.context import Context
    from tutor.curriculum.plan_context import Scope
    from tutor.curriculum.records import Module

REPAIR_ROUNDS: Final = 3
_PER_JOB: Final = 1000  # draft order: job n's k-th card sorts as n * 1000 + k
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
    banned: tuple[str, ...] = ()  # words no card may contain (``never_name``)
    lean: bool = False  # profile code_check "lean": each card's code must compile

    def about(self) -> str:
        """The scope as the judge and repair call see it, the style last."""
        return card_style.add(self.scope.about(), self.style)


NAMES: Final = "names_tool"
"""A card has a word the profile's ``never_name`` lists (``card_style.banned``)."""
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


def _code(rec: CardRec, batch: Batch, *, hard: bool) -> list[quality.Problem]:
    """What the code checks find: the card rules, the gated one, banned words."""
    found = quality.problems(
        rec.front, rec.back, rec.mnemonic, hard=hard, requires=rec.requires
    )
    if batch.gated and definition_front(rec.front):
        why = "a bare definition front; name a cue he can see in a statement or code"
        found.append(quality.Problem(DEFINITION, why))
    said = (rec.front, rec.back, rec.mnemonic, rec.excerpt, rec.code)
    if names := card_style.named(batch.banned, *said):
        why = f"names {', '.join(names)}: this module names none; ask the general idea"
        found.append(quality.Problem(NAMES, why))
    return found


@dataclass
class _Run:
    """One vetting's shared state; the cards are vetted side by side."""

    ctx: Context
    batch: Batch
    out: Vetted
    lock: threading.Lock = field(default_factory=threading.Lock)
    used: set[str] = field(default_factory=set)  # ids handed out so far
    kept: list[tuple[tuple[int, ...], str, CardRec]] = field(default_factory=list)
    dropped: list[tuple[tuple[int, ...], str]] = field(default_factory=list)

    def drop(self, at: tuple[int, ...], key: str, why: str) -> None:
        with self.lock:
            self.dropped.append((at, f"{key}: {why}"))

    def name(self, item: object, free: set[str]) -> tuple[str, CardRec] | str:
        """``one`` under the lock: the id it picks is taken at once.

        ``free``: the id of the card a repair fixes; one replacement takes it
        back.
        """
        with self.lock:
            got = one(
                self.ctx,
                self.batch.scope.module,
                {*self.batch.taken, *self.used} - free,
                self.batch.found,
                item,
            )
            if not isinstance(got, str):
                self.used.add(got[0])
                free.discard(got[0])
            return got


def _problem(
    run: _Run, item: object, n: int, free: set[str]
) -> tuple[str, str, CardRec | None]:
    """(key, why it fails or "", the card) for one drafted card.

    In order: the deck's rules, the code checks, Lean (before the judge: its
    error is the repair hint), then the judge.
    """
    batch = run.batch
    got = run.name(item, free)
    if isinstance(got, str):
        hint = card_fit.detail(item) if isinstance(item, dict) else ""
        return _label(item, n), f"{got} ({hint})" if hint else got, None
    cid, rec = got
    broken = _code(rec, batch, hard=cid in batch.hard)
    if broken:
        return cid, quality.describe(broken), rec
    if batch.lean:
        refused = lean_check.check({cid: rec.code})
        if cid in refused:
            return cid, refused[cid], rec
    said = quality_judge.judge(run.ctx, batch.about(), {cid: rec}, set(batch.hard))
    return cid, quality.describe(said[cid]) if said[cid] else "", rec


def _tall(run: _Run, key: str, why: str) -> bool:
    """Count a too-tall ``why`` for ``key``; True once it is past its redrafts."""
    if TOO_TALL not in why:
        return False
    with run.lock:
        run.out.tall[key] = run.out.tall.get(key, 0) + 1
        over = run.out.tall[key] > TALL_REDRAFTS
    if over:
        _logger.warning(
            "card %s dropped: still %s after %d redrafts", key, why, TALL_REDRAFTS
        )
    return over


_Job = tuple[tuple[int, ...], object, set[str], str]
"""Where the card sits, the drafted item, the id it may take back, and
why it already failed ("": not checked yet)."""


def _card(run: _Run, job: _Job) -> None:
    """Vet one drafted card on its own.

    A failure goes to its own repair call and each replacement through the
    same steps, at most :data:`REPAIR_ROUNDS` deep.
    """
    at, item, free, known = job
    if known:  # failed elsewhere (the final audit): straight to its repair
        key, why, rec = _label(item, at[-1]), known, None
    else:
        key, why, rec = _problem(run, item, at[-1], free)
    if not why and rec is not None:
        with run.lock:
            run.kept.append((at, key, rec))
        return
    depth = len(at) - 1
    if _tall(run, key, why) or depth == REPAIR_ROUNDS:
        run.drop(at, key, why)
        return
    with run.lock:
        run.out.rounds = max(run.out.rounds, depth + 1)
    batch = run.batch
    fixed = quality_judge.repair(
        run.ctx, batch.about(), texts(batch.found), {key: (item, why)}
    )
    if not fixed:  # the model left it out: an opinion, an unsupported fact
        run.drop(at, key, why)
        return
    back = {key}  # the id of the card fixed, for one replacement
    fanout.each(
        lambda job: _card(run, job),
        [((*at, n), got, back, "") for n, got in enumerate(fixed)],
    )


def vet(
    ctx: Context,
    batch: Batch,
    items: list[object],
    failed: dict[str, str] | None = None,
) -> Vetted:
    """Check ``items`` (drafted cards), repairing failures up to 3 times.

    ``failed``: item id -> why it already failed; such an item goes to its
    repair call first (a repeated judge call would replay its old pass).

    Each card goes through its checks, judge and repairs on its own, side
    by side (``fanout``): a card that needs a repair holds up no other.
    The kept cards stay in draft order (a card's replacements in its
    place), at most ``batch.limit`` of them. A ``RequestError`` from the
    model propagates: nothing half-vetted is returned.
    """
    run = _Run(ctx, batch, Vetted())
    fanout.each(
        lambda job: _card(run, job),
        [
            ((n,), item, set(), (failed or {}).get(_label(item, n), ""))
            for n, item in enumerate(items[: batch.limit])
        ],
    )
    return _done(run)


def stream[J](
    ctx: Context,
    batch: Batch,
    jobs: Sequence[J],
    write: Callable[[J], list[object]],
) -> Vetted:
    """:func:`vet` on cards still to be written.

    ``write(job)`` drafts the cards of one job (``outline.plan``'s one-card
    call), and each is checked in that job's own thread as soon as it
    returns, so a slow card's draft holds up no other card's checks.
    """
    run = _Run(ctx, batch, Vetted())

    def one(pair: tuple[int, J]) -> None:
        n, job = pair
        for k, item in enumerate(write(job)):
            _card(run, ((n * _PER_JOB + k,), item, set(), ""))

    fanout.each(one, list(enumerate(jobs[: batch.limit])))
    return _done(run)


def _done(run: _Run) -> Vetted:
    """The kept cards in draft order, at most ``batch.limit``; the drops."""
    out, batch = run.out, run.batch
    ranked = sorted(run.kept, key=lambda hit: hit[0])
    for _, cid, rec in ranked[: batch.limit]:
        out.kept[cid] = rec
    out.dropped += [
        f"{cid}: over the module's {batch.limit} cards"
        for _, cid, _ in ranked[batch.limit :]
    ]
    out.dropped += [why for _, why in sorted(run.dropped, key=lambda hit: hit[0])]
    return out
