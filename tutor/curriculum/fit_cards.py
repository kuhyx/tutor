# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``python -m tutor fit-cards [--subject S] [--dry-run] [--data DIR]``.

Finds every live card too tall for one phone page (``tutor.card_fit``,
``DOCS-contract-card-code.md`` §2) and rewrites it so it fits:

- ``--dry-run``: one line per subject with the count and the ids; nothing
  is written, exit 0.
- Otherwise every subject's ``cards.json`` is first copied to
  ``backups/fit-cards-<time>/<subject>/cards.json``. Each too-tall card goes
  through the redraft path on the draft tier: the card rules and the
  excerpt check (``vet``), the repair call told ``too tall for a phone:
  <field>`` (at most ``vet.TALL_REDRAFTS`` times). One card back: it
  replaces the old one IN PLACE (same id, ``rev`` + 1, its ``requires``,
  order, schedule and review history kept: they key on the id). Several
  back (the model split the idea), or none after the redrafts and a last
  call asking for two cards that do: the existing split (``card_split``:
  new ids with ``split_of``, the original suspended, the children start
  fresh). A card that still cannot fit is left as it is and listed.

Writes go through the subject store (``SubjectStore.commit``: ``meta.rev``
+ 1, which the live worker re-publishes, so the phone gets the change by
the normal sync). The store's lock (``subject_store.LOCK``) is process-wide
only, so against a running server this tool: holds ``fit-cards.lock``
(one run per data dir), waits before every model call and every write
while a learner's reply is in flight (``redraft_task.reply_in_flight``, the
deploy script's rule), and re-reads the card under the lock right before
writing, skipping it when its ``rev`` changed meanwhile. A re-run finds
only what is still too tall (0 once all fit).
"""

from __future__ import annotations

import argparse
from dataclasses import asdict, dataclass, field, replace
import fcntl
import logging
from pathlib import Path
import shutil
import sys
import time
from typing import TYPE_CHECKING, Final

from tutor import card_fit
from tutor.cards import CardError
from tutor.curriculum import card_rules, card_split, quality_judge, vet, webpages
from tutor.curriculum.context import Context
from tutor.curriculum.errors import BAD_REQUEST, CLAUDE_UNAVAILABLE, RequestError
from tutor.curriculum.plan_context import Scope
from tutor.curriculum.redraft import gather
from tutor.curriculum.subject_store import LOCK, Change
from tutor.curriculum.theory_phase import GATED
from tutor.relay.redraft_task import reply_in_flight
from tutor.store import data_dir

if TYPE_CHECKING:
    from collections.abc import Callable

    from tutor.curriculum import wiki
    from tutor.curriculum.records import CardRec

    Wait = Callable[[Context], None]

LOCK_FILE: Final = "fit-cards.lock"
POLL_S: Final = 2.0
TWO_CARDS: Final = (
    "it did not fit one phone page after the redrafts: make it two cards "
    "(for code: the setup, then the core loop), each fitting the page"
)
REWRITTEN: Final = "rewritten"
SPLIT: Final = "split"
_logger = logging.getLogger(__name__)


def too_tall(ctx: Context, subject: str) -> dict[str, str]:
    """Live card id -> ``too tall for a phone: <field>``, in file order."""
    return {
        cid: why
        for cid, rec in ctx.subjects.cards(subject).items()
        if not rec.suspended and (why := rec.too_tall())
    }


def idle(ctx: Context) -> None:
    """Block until no learner's reply is in flight (the live server's chat)."""
    while reply_in_flight(ctx.data_dir / "sessions", time.time()):
        time.sleep(POLL_S)


def backup(ctx: Context, subjects: list[str], tool: str = "fit-cards") -> Path:
    """Copy each subject's ``cards.json`` to ``backups/<tool>-<time>/``."""
    stamp = time.strftime("%Y%m%d-%H%M%S", time.localtime(ctx.clock() / 1000))
    target = ctx.data_dir / "backups" / f"{tool}-{stamp}"
    n = 1
    while target.exists():
        n += 1
        target = target.with_name(f"{tool}-{stamp}-{n}")
    for subject in subjects:
        found = ctx.subjects.dir(subject) / "cards.json"
        if found.is_file():
            (target / subject).mkdir(parents=True)
            shutil.copy2(found, target / subject / "cards.json")
    target.mkdir(parents=True, exist_ok=True)
    return target


@dataclass
class Report:
    """What one subject's pass did: card id -> outcome."""

    subject: str
    tall: dict[str, str] = field(default_factory=dict)  # id -> why, before
    done: dict[str, str] = field(default_factory=dict)  # id -> outcome

    def line(self) -> str:
        """The subject's summary line: counts, then the ids still too tall."""
        kinds = [outcome.split(":", 1)[0] for outcome in self.done.values()]
        left = [c for c, o in self.done.items() if o.split(":", 1)[0] not in _FIXED]
        return (
            f"{self.subject}: {len(self.tall)} too tall, "
            f"{kinds.count(REWRITTEN)} rewritten, {kinds.count(SPLIT)} split, "
            f"{len(left)} left" + (f": {', '.join(left)}" if left else "")
        )


_FIXED: Final = frozenset({REWRITTEN, SPLIT})


def _waiting(ctx: Context, wait: Wait) -> Context:
    """``ctx`` on the draft tier, waiting for an idle chat before each call."""

    def model(system: str, prompt: str, schema: dict[str, object]) -> dict[str, object]:
        wait(ctx)
        return ctx.draft(system, prompt, schema)

    return replace(ctx, model=model, draft=model)


def _vetted(
    ctx: Context, batch: vet.Batch, cid: str, rec: CardRec
) -> dict[str, CardRec]:
    """The fitting card(s) the redraft path makes of ``rec`` ({}: none)."""
    item = vet.as_item(cid, rec, batch.found)
    kept = vet.vet(ctx, batch, [item]).kept
    if kept:
        return kept
    hint = card_fit.detail(asdict(rec))
    why = f"{rec.too_tall()} ({hint}); {TWO_CARDS}"
    texts = vet.texts(batch.found)
    items = quality_judge.repair(ctx, batch.scope.about(), texts, {cid: (item, why)})
    return vet.vet(ctx, batch, items).kept


def _in_place(ctx: Context, subject: str, cid: str, was: CardRec, new: CardRec) -> str:
    """Write ``new``'s text over ``cid`` (rev + 1); returns the outcome."""
    with LOCK:  # re-read: the live server may have written meanwhile
        meta, plan = ctx.subjects.need_meta(subject), ctx.subjects.plan(subject)
        cards = ctx.subjects.cards(subject)
        cur = cards.get(cid)
        if plan is None or cur is None or cur.suspended or cur.rev != was.rev:
            return "changed: the card changed meanwhile, run again"
        cur.front, cur.back, cur.source = new.front, new.back, new.source
        cur.excerpt, cur.mnemonic, cur.code = new.excerpt, new.mnemonic, new.code
        cur.rev += 1
        try:
            card_rules.check_set(cards, {m.id: m for m in plan.modules}, [cid])
        except CardError as err:
            _logger.warning("fit-cards %s/%s: rewrite refused: %s", subject, cid, err)
            return f"refused: {err}"
        ctx.subjects.commit(subject, meta, Change(cards=cards))
    return REWRITTEN


def _split(ctx: Context, subject: str, cid: str, kept: dict[str, CardRec]) -> str:
    """The existing split of ``cid`` into ``kept``; returns the outcome."""
    parts = [
        card_split.Part(r.front, r.back, r.source, r.excerpt, r.code, r.mnemonic)
        for r in list(kept.values())[: card_split.MAX_PARTS]
    ]
    try:
        _, ids = card_split.split(ctx, subject, cid, parts)
    except RequestError as err:
        _logger.warning("fit-cards %s/%s: split refused: %s", subject, cid, err.message)
        return f"refused: {err.message}"
    return f"{SPLIT}: {', '.join(ids)}"


def fit_one(ctx: Context, subject: str, cid: str, wait: Wait = idle) -> str:
    """Make ``cid`` fit a phone page; returns the outcome (``rewritten``...)."""
    meta, plan = ctx.subjects.need_meta(subject), ctx.subjects.plan(subject)
    rec = ctx.subjects.cards(subject)[cid]
    module = plan.module(rec.module) if plan else None
    if module is None:
        return f"skipped: no module {rec.module}"
    page: wiki.Source | None = gather.cited(ctx, rec.source)
    if page is None:
        return f"skipped: cannot read {rec.source}"
    pins = webpages.module_pins(ctx.subjects.dir(subject), module.id)
    batch = vet.Batch(
        Scope(meta, module, plan, pins),
        [page],
        frozenset(ctx.subjects.cards(subject)) - {cid},
        limit=card_split.MAX_PARTS,
        gated=subject in GATED,
    )
    drafting = _waiting(ctx, wait)
    kept = _vetted(drafting, batch, cid, rec)
    if not kept:
        return f"unfit: {rec.too_tall()}"
    wait(ctx)
    if len(kept) == 1:
        return _in_place(ctx, subject, cid, rec, next(iter(kept.values())))
    return _split(drafting, subject, cid, kept)


def fit_subject(ctx: Context, subject: str, wait: Wait = idle) -> Report:
    """Fit every too-tall live card of ``subject``.

    ``claude_unavailable`` propagates (the run stops; run it again later).
    """
    out = Report(subject, too_tall(ctx, subject))
    for cid in out.tall:
        try:
            out.done[cid] = fit_one(ctx, subject, cid, wait)
        except RequestError as err:
            if err.code == CLAUDE_UNAVAILABLE:
                raise
            out.done[cid] = f"error: {err.message}"
        _logger.warning("fit-cards %s/%s: %s", subject, cid, out.done[cid])
    return out


def _subjects(ctx: Context, only: str | None) -> list[str]:
    """Every subject (archived ones too), or just ``only``."""
    every = ctx.subjects.subjects(archived=True)
    if only is not None and only not in every:
        msg = f"unknown subject {only!r}"
        raise RequestError(BAD_REQUEST, msg)
    return [only] if only else every


def run(
    ctx: Context, only: str | None, *, dry_run: bool, wait: Wait = idle
) -> list[str]:
    """The pass (or its dry run); returns the lines to print."""
    names = _subjects(ctx, only)
    if dry_run:
        found = {s: too_tall(ctx, s) for s in names}
        total = sum(len(t) for t in found.values())
        lines = [
            f"{s}: {len(t)} too tall" + (f": {', '.join(t)}" if t else "")
            for s, t in found.items()
        ]
        return [*lines, f"dry run, nothing written: {total} too tall"]
    with (ctx.data_dir / LOCK_FILE).open("w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            msg = f"another fit-cards run holds {ctx.data_dir / LOCK_FILE}"
            raise RequestError(BAD_REQUEST, msg) from None
        saved = backup(ctx, ctx.subjects.subjects(archived=True))
        lines = [f"backed up every cards.json to {saved}"]
        for subject in names:
            lines.append(fit_subject(ctx, subject, wait).line())
    left = sum(len(too_tall(ctx, s)) for s in names)
    return [*lines, f"{left} too tall left"]


def main(
    argv: list[str],
    make: Callable[[Path], Context] = Context,
    wait: Wait = idle,
) -> int:
    """CLI entry (``__main__.TOOLS``): 0 when nothing too tall is left."""
    parser = argparse.ArgumentParser(
        prog="python -m tutor fit-cards", description=__doc__
    )
    parser.add_argument("--subject", default=None, help="only this subject")
    parser.add_argument("--dry-run", action="store_true", help="only report")
    parser.add_argument("--data", type=Path, default=None, help="data dir")
    args = parser.parse_args(argv)
    ctx = make(args.data or data_dir())
    try:
        lines = run(ctx, args.subject, dry_run=args.dry_run, wait=wait)
    except RequestError as err:
        _logger.warning("fit-cards refused: %s", err.message)
        print(f"refused: {err.message}", file=sys.stderr)
        return 2
    print("\n".join(lines))
    return 0 if args.dry_run or lines[-1].startswith("0 ") else 1
