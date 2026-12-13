# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Fix one flagged card right away, from the learner's flag reasons.

One draft-tier call per try sees the card, its open flags (``flag_scan``),
the live cards of its module and the subject's ``card_style``, and answers
with the card's new text (and Lean proof), new cards to teach BEFORE it and
cards of the module it should require, or a module to learn first.
Then, in order:

1. a Lean-checked module (``lean_check.wanted``): every proof of the reply
   compiles (``lean_check.check``), else the reply goes back with Lean's
   errors;
2. a flag that arrived since the call joins the fix: the reply goes back
   with the new reasons, to be built on, not started over;
3. a flag that asks for more than cards (a topic to learn first) gets a
   new module before the card's module (``plan_insert``; one added
   meanwhile by another fix sends the ask back, to avoid a twin);
4. the new cards go in before the card (``card_prereq.prereq``, up to
   :data:`MAX_BEFORE`: small atomic cards, as many as the learner needs;
   card rules, excerpt check), then ``card_edit`` saves the card itself
   with its new text, proof and ``requires``: its ``rev`` goes up, so its
   flags clear.

A refusal at any step goes back to the model with the reason, at most
:data:`MAX_TRIES` calls in all. New cards a refused try already added stay
(the next try sees them in the module and requires them). The caller runs
one fix at a time per module (``relay.flag_task``), so a second fix sees the
cards the first one added and never adds the same card twice.
"""

from __future__ import annotations

from dataclasses import asdict, dataclass, field
import json
import logging
from typing import TYPE_CHECKING, Any, Final

from tutor.curriculum import (
    card_edit,
    card_ops,
    card_prereq,
    card_split,
    card_style,
    flag_scan,
    lean_check,
    plan_insert,
)
from tutor.curriculum.errors import RequestError
from tutor.curriculum.modelcall import STRING, array_of, strict_object
from tutor.curriculum.redraft import run
from tutor.curriculum.subject_store import read_json, write_json

if TYPE_CHECKING:
    from collections.abc import Callable

    from tutor.curriculum.context import Context
    from tutor.curriculum.records import CardRec

MAX_TRIES: Final = 4
MAX_BEFORE: Final = 12  # new cards one fix may put before the card
_logger = logging.getLogger(__name__)
_PART: Final = strict_object(
    {"front": STRING, "back": STRING, "code": STRING, "source": STRING, "quote": STRING}
)
SCHEMA: Final = strict_object(
    {
        "front": STRING,
        "back": STRING,
        "code": STRING,
        "source": STRING,
        "quote": STRING,
        "before": array_of(_PART),
        "requires": array_of(STRING),
        "note": STRING,
        "module": strict_object({"title": STRING, "summary": STRING}),
    }
)
SYSTEM: Final = """\
You fix one flashcard that the learner flagged. Do what every flag reason \
asks; the learner wrote them in a hurry, read them generously.

Answer with:
- `front`, `back`: the card's new question and its exact answer ("" keeps \
the old text). One question per card; the back answers exactly the front.
- `code`: the card's code (a Lean 4 proof when the subject checks Lean); \
"" keeps the old code. A proof states the card's own claim in Lean and \
proves it with Mathlib, no `sorry`; a new front needs a matching proof.
- `source`, `quote`: "" keeps the card's page. A new page: its URL in \
`source`, a few words of its sentence that supports the answer in `quote`.
- `before`: 0-12 NEW cards the learner must learn before this one, e.g. a \
symbol or term the flag says he does not know (each: front, back, code, \
source "" for the card's own page, quote: a few words of the page's \
sentence that supports the answer). Never a card the module already has. \
Small atomic cards are the goal: one fact per card. Add as many as the \
learner needs; many small cards beat one big card. When the flagged card \
holds more than one fact, keep one on it and move the rest to `before`.
- `requires`: ids of cards ALREADY in the module (listed below) that teach \
what this card needs; use them instead of a new card.
- `note`: one line for the learner: what you changed, and what a flag asks \
for that one card cannot give.
- `module`: title "" unless a flag asks for more than a few cards can \
teach, e.g. a topic or a course to learn first (such as Lean 4 before Lean \
proofs). Then a NEW module goes in right before this card's module and is \
taught first: its title, and a summary of what its cards must teach (the \
card writer reads it). Never one the subject's modules (listed below) \
already cover. Still fix the card as far as one card can.

Math in front and back is LaTeX: `$...$` inline. Explain every symbol and \
name on the card, or teach it in a card before it."""


@dataclass
class Outcome:
    """How a fix ended."""

    subject: str
    card: str
    eids: list[str]
    ok: bool
    note: str = ""
    bigger: str = ""  # the title of a module a flag asked for
    module: str = ""  # its id, put in before the card's module
    added: list[str] = field(default_factory=list)
    rev: int = 0
    tries: int = 0
    why: str = ""  # the last refusal when not ok


def _brief(rec: CardRec) -> dict[str, Any]:
    return {"front": rec.front, "back": rec.back, "requires": rec.requires}


def _plan(ctx: Context, subject: str) -> list[dict[str, str]]:
    plan = ctx.subjects.plan(subject)
    mods = plan.modules if plan is not None else []
    return [{"id": m.id, "title": m.title, "summary": m.summary} for m in mods]


def _prompt(
    ctx: Context, flagged: flag_scan.Flagged, past: list[str]
) -> tuple[str, dict[str, Any]]:
    """The prompt and the module's profile (``card_style.for_module``)."""
    cards = ctx.subjects.cards(flagged.subject)
    flagged.seen = [m["id"] for m in _plan(ctx, flagged.subject)]
    rec = cards[flagged.card]
    profile = card_style.for_module(
        ctx.subjects.profile_raw(flagged.subject), flagged.module
    )
    module = {
        cid: _brief(c)
        for cid, c in sorted(cards.items(), key=lambda kv: kv[1].order)
        if c.module == flagged.module and not c.suspended and cid != flagged.card
    }
    card = {
        "id": flagged.card,
        **_brief(rec),
        "code": rec.code,
        "source": rec.source,
        "excerpt": rec.excerpt,
    }
    parts = [
        f"Subject: {flagged.subject}; module: {flagged.module}",
        f"The flagged card:\n{json.dumps(card, ensure_ascii=False, indent=1)}",
        "The learner's flag reasons:\n" + "\n".join(f"- {r}" for r in flagged.reasons),
        f"The module's other live cards:\n{json.dumps(module, ensure_ascii=False)}",
        "The subject's modules, in teaching order:\n"
        + json.dumps(_plan(ctx, flagged.subject), ensure_ascii=False),
        *past,
    ]
    return card_style.add("\n\n".join(parts), card_style.of(profile)), profile


def _proofs(reply: dict[str, Any], rec: CardRec) -> dict[str, str]:
    codes = {"the card": str(reply.get("code") or "") or rec.code}
    for i, part in enumerate(reply.get("before") or []):
        codes[f"new card {i + 1}"] = str(part.get("code") or "")
    return codes


def _apply(ctx: Context, flagged: flag_scan.Flagged, reply: dict[str, Any]) -> Outcome:
    """Add the new cards, then save the card itself (rev + 1)."""
    subject, cid = flagged.subject, flagged.card
    out = Outcome(subject, cid, flagged.eids, ok=True, note=str(reply.get("note", "")))
    ask = reply.get("module") or {}
    out.bigger = " ".join(str(ask.get("title", "")).split())
    if out.bigger:
        about = (out.bigger, str(ask.get("summary", "")))
        out.module = plan_insert.insert_before(
            ctx, subject, flagged.module, about, flagged.seen
        )
    before = [
        card_split.Part(
            str(p.get("front", "")),
            str(p.get("back", "")),
            str(p.get("source", "")),
            str(p.get("quote", "")),
            str(p.get("code", "")),
        )
        for p in reply.get("before") or []
    ]
    if before:
        _, out.added = card_prereq.prereq(ctx, subject, cid, before, MAX_BEFORE)
    old = ctx.subjects.cards(subject)[cid]
    front = " ".join(str(reply.get("front", "")).split()) or old.front
    back = " ".join(str(reply.get("back", "")).split()) or old.back
    url = str(reply.get("source", "")).strip() or old.source
    excerpt = old.excerpt
    if url != old.source:
        excerpt = card_ops.quoted(ctx, url, (front, back), str(reply.get("quote", "")))
    extra = [str(r) for r in reply.get("requires") or [] if str(r) != cid]
    body = {
        "subject": subject,
        "card": cid,
        "module": old.module,
        "front": front,
        "back": back,
        "source": url,
        "excerpt": excerpt,
        "requires": list(dict.fromkeys([*old.requires, *extra])),
        "code": str(reply.get("code") or "") or old.code,
    }
    out.rev = int(card_edit.card_edit(body, ctx)["rev"])
    return out


def _fresh(ctx: Context, flagged: flag_scan.Flagged) -> list[tuple[str, str]]:
    """Flags on the card that arrived after ``flagged`` was read: (eid, reason)."""
    now = flag_scan.of_card(ctx, flagged.subject, flagged.card)
    if now is None:
        return []
    pairs = zip(now.eids, now.reasons, strict=True)
    return [(e, r) for e, r in pairs if e not in flagged.eids]


def _try(ctx: Context, flagged: flag_scan.Flagged, past: list[str]) -> Outcome | str:
    """One model call and what follows it: the outcome, or why it went back."""
    prompt, profile = _prompt(ctx, flagged, past)
    reply = ctx.draft(SYSTEM, prompt, SCHEMA)
    shown = json.dumps(reply, ensure_ascii=False)
    rec = ctx.subjects.cards(flagged.subject)[flagged.card]
    if lean_check.wanted(profile):
        broken = lean_check.check(_proofs(reply, rec))
        if broken:
            why = "; ".join(f"{k}: {w}" for k, w in broken.items())
            past.append(f"Your last answer:\n{shown}\nLean refused it: {why}")
            return why
    fresh = _fresh(ctx, flagged)
    if fresh:
        flagged.eids += [e for e, _ in fresh]
        flagged.reasons += [r for _, r in fresh]
        past.append(
            f"Your last answer:\n{shown}\nThe learner flagged the card again "
            "meanwhile (now in the reasons above): build on your answer."
        )
        return "a new flag arrived"
    try:
        return _apply(ctx, flagged, reply)
    except RequestError as err:
        _logger.warning("flag fix of %s refused: %s", flagged.card, err.message)
        past.append(f"Your last answer:\n{shown}\nIt was refused: {err.message}")
        return err.message


def fix(
    ctx: Context, flagged: flag_scan.Flagged, wait: Callable[[], None] = lambda: None
) -> Outcome:
    """Fix ``flagged``'s card; when it ends, done or not, its flags are tried.

    ``wait`` blocks before each model call (a learner's reply goes first). A
    model or toolchain failure raises and marks nothing: the caller retries.
    """
    past: list[str] = []
    out = Outcome(flagged.subject, flagged.card, flagged.eids, ok=False)
    while out.tries < MAX_TRIES:
        wait()
        got = _try(ctx, flagged, past)
        out.tries += 1
        if isinstance(got, Outcome):
            got.tries, out = out.tries, got
            break
        out.why = got
    out.eids = flagged.eids
    flag_scan.mark(ctx, flagged.eids)
    _log(ctx, out)
    return out


def _log(ctx: Context, out: Outcome) -> None:
    """Append ``out`` to ``redraft/flag_fixes.json`` (newest last, 200 kept)."""
    where = run.root(ctx) / "flag_fixes.json"
    raw = read_json(where, [])
    rows = raw if isinstance(raw, list) else []
    rows.append({"at": ctx.clock(), **asdict(out)})
    write_json(where, rows[-200:])
    level = logging.INFO if out.ok else logging.WARNING
    _logger.log(level, "flag fix %s/%s: %s", out.subject, out.card, asdict(out))
