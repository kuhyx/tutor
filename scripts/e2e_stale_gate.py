#!/usr/bin/env python3
# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""F35: a due card rewritten on the PC opens its review in an open Session.

kuhy, 2026-12-24 (todo d66b6bd4): he flagged a due card, the PC rewrote it
(rev 2, so the flag no longer counted) and held every next card for its
review; the phone still had rev 1, saw a flagged card and opened nothing.

* ``seed <data> --subject S`` (``up --stale-gate``): one card of another
  subject T is the only due card, so the worker holds S's next card for it.
  A card due already is kept, else an old Again makes one due; every other
  due card is reviewed Good now. S's newest session is stopped, so Continue
  asks for a new card. Writes ``<sandbox>/f35_seed.json``.
* The flow (one call, no model): Continue learning is refused and T's
  review opens; Back; the card is rewritten in the sandbox (rev + 1) and a
  second "phone" flags the old rev; once the worker published the rewrite,
  the review glyph must open the review again, with the new front.
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import sys
import time
from typing import TYPE_CHECKING, Any, Final
import uuid

from e2e_flow import FlowError
from e2e_seed import AGAIN, GAP_MS, GOOD, SeedError, _sandboxed, _stop_newest

from tutor.curriculum import retained
from tutor.curriculum.context import Context
from tutor.curriculum.eventlog import review_event
from tutor.curriculum.fold import fold
from tutor.curriculum.ids import ulid
from tutor.curriculum.subject_store import Change
from tutor.curriculum.theory_phase import GATED

if TYPE_CHECKING:
    from e2e_flow import Flow

SEED_FILE: Final = "f35_seed.json"
GLYPH: Final = "Review the 1 due card first."
REWRITTEN: Final = "Rewritten on the PC: "
PUBLISH_S: Final = 30.0


def _good_now(ctx: Context, key: str, now: int) -> dict[str, Any]:
    """A Good a minute ago on ``subject/card``: no longer due."""
    subject, _, cid = key.partition("/")
    rev = ctx.subjects.cards(subject)[cid].rev
    span = (now - GAP_MS - 5000, now - GAP_MS)
    return review_event((subject, cid), GOOD, dev=ctx.device, span=span, rev=rev)


def _lapses(
    ctx: Context, events: list[dict[str, Any]], subject: str
) -> list[dict[str, Any]]:
    """An Again right after the last event of each card that may hold S."""
    folded = fold(events)
    last: dict[tuple[str, str], int] = {}
    for e in events:
        if "c" in e:
            ref = (e["s"], e["c"])
            last[ref] = max(last.get(ref, 0), int(e["at"]))
    found = []
    for name in ctx.subjects.subjects():
        if name == subject or name in GATED:
            continue
        for cid, card in ctx.subjects.cards(name).items():
            state = folded.card(name, cid)
            if card.suspended or not state.taught or state.flagged(card.rev):
                continue
            at = last[name, cid] + GAP_MS
            span = (at - 5000, at)
            found.append(
                review_event(
                    (name, cid), AGAIN, dev=ctx.device, span=span, rev=card.rev
                )
            )
    return sorted(found, key=lambda e: (e["at"], e["s"], e["c"]))


def _lapse(ctx: Context, subject: str, now: int) -> str:
    """Add the first Again that makes its card the only due one; its key."""
    events = ctx.log.read()
    for lapse in _lapses(ctx, events, subject):
        key = f"{lapse['s']}/{lapse['c']}"
        if retained.hold(ctx, fold([*events, lapse]), now, subject).cards == (key,):
            ctx.log.append([lapse])
            return key
    msg = f"no taught card outside {subject} can be the only due one"
    raise SeedError(msg)


def seed(data: Path, subject: str, now: int) -> dict[str, Any]:
    """Make one card of another subject the only due one (module doc)."""
    _sandboxed(data)
    ctx = Context(data, device=str(uuid.uuid4()))
    if subject in GATED:
        msg = f"{subject} is a LeetCode subject: only its own cards hold it"
        raise SeedError(msg)
    if not set(ctx.subjects.cards(subject)) - ctx.fold().taught_ids(subject):
        msg = f"{subject} has no untaught card to hold"
        raise SeedError(msg)
    due = retained.hold(ctx, ctx.fold(), now, subject).cards
    key = next((k for k in due if not k.startswith(f"{subject}/")), "")
    ctx.log.append([_good_now(ctx, k, now) for k in due if k != key])
    if not key:
        key = _lapse(ctx, subject, now)
    _stop_newest(data, subject)
    other, _, cid = key.partition("/")
    card = ctx.subjects.cards(other)[cid]
    out = {
        "subject": other,
        "title": ctx.subjects.need_meta(other).title,
        "card": cid,
        "rev": card.rev,
        "front": card.front,
    }
    (data.parent / SEED_FILE).write_text(json.dumps(out))
    return out


def rewrite(data: Path, seed_: dict[str, Any]) -> int:
    """The PC's rewrite of the card on disk; its new rev."""
    ctx = Context(data, device="e2e")
    subject = str(seed_["subject"])
    cards = ctx.subjects.cards(subject)
    card = cards[seed_["card"]]
    card.rev, card.front = card.rev + 1, REWRITTEN + card.front
    ctx.subjects.commit(subject, ctx.subjects.need_meta(subject), Change(cards=cards))
    return card.rev


def _flag(flow: Flow, seed_: dict[str, Any]) -> None:
    """The phone's flag of the old wording, in the app's shape."""
    now, dev = int(time.time() * 1000), str(uuid.uuid4())
    event = {
        "k": "flag",
        "s": seed_["subject"],
        "c": seed_["card"],
        "at": now,
        "rev": seed_["rev"],
        "reason": "e2e F35",
    }
    flow.db.put(f"log/{dev}/{ulid(now)}", event)


def _review_open(flow: Flow, *parts: str, timeout: float = 20) -> None:
    """The review bar's text (it runs together with Back) and ``parts`` show."""
    flow.step(f"the review is open: {', '.join(parts)}")
    deadline = time.monotonic() + timeout
    while not all(p in (text := flow.browser.page_text()) for p in parts):
        if time.monotonic() > deadline:
            msg = f"the review did not open: want {parts}; saw: {text[:400]!r}"
            raise FlowError(msg)
        time.sleep(0.5)


def _published(flow: Flow, seed_: dict[str, Any], rev: int) -> None:
    """The emulator has the card at ``rev``."""
    flow.step(f"the worker published {seed_['card']} rev {rev}")
    deadline = time.monotonic() + PUBLISH_S
    while True:
        node = flow.db.node(f"subjects/{seed_['subject']}/cards").get(seed_["card"])
        got = node.get("rev", 1) if isinstance(node, dict) else None
        if got == rev:
            return
        if time.monotonic() > deadline:
            msg = f"{seed_['card']} is at rev {got} after {PUBLISH_S:.0f} s"
            raise FlowError(msg)
        time.sleep(0.5)


def f35(flow: Flow) -> None:
    """The review of a card rewritten meanwhile still opens (module doc)."""
    data = Path(flow.args.data)
    seed_ = json.loads((data.parent / SEED_FILE).read_text())
    key, title = f"{seed_['subject']}/{seed_['card']}", f"Review: {seed_['title']}"
    flow.home()
    before = flow.rids()
    flow.tap("Continue learning", timeout=30)
    result = flow.start_result(before)
    flow.step(f"the refusal names only {key}")
    if result.get("gate_cards") != [key] or result.get("retained_due") != 1:
        msg = f"want gate_cards [{key}], got {json.dumps(result)[:300]}"
        raise FlowError(msg)
    _review_open(flow, title, seed_["front"])
    flow.tap("Back")
    flow.expect(GLYPH)
    flow.shot("held")
    flow.step("the PC rewrites the card, then the old wording's flag lands")
    rev = rewrite(data, seed_)  # first: the worker never sees the card flagged
    _flag(flow, seed_)
    _published(flow, seed_, rev)
    flow.tap(GLYPH)
    _review_open(flow, title, REWRITTEN + seed_["front"])
    flow.shot("rewritten")


def main() -> int:
    """CLI entry: ``seed`` (see the module docstring)."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("what", choices=["seed"])
    parser.add_argument("data", type=Path)
    parser.add_argument("--subject", required=True)
    args = parser.parse_args()
    found = seed(args.data, args.subject, int(time.time() * 1000))
    line = f"e2e seed F35: {found['subject']}/{found['card']} holds {args.subject}"
    sys.stdout.write(line + "\n")  # the seed's evidence in `up`'s output
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
