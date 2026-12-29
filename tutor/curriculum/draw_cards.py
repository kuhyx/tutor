# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``python -m tutor draw-cards``: a drawing for every live card that has none.

kuhy, 2026-12-29: "back fill ALL questions with nice renders graphics starting
with the ones j did not finish yet". ``DOCS-contract-card-code.md`` "A card can
hold a `visual`".

The draft tier draws a few cards of one subject per call (:data:`BATCH`,
``--jobs`` calls at once). ``card_visual.check`` and, where ``glslangValidator``
is installed, a GLSL compile judge each drawing; a refused one goes back once
with the reason. Order: cards not taught yet, then the taught ones, archived
subjects last.

Each batch is one commit through ``card_ops.draw`` (``meta.rev`` + 1: the live
worker publishes it; the card's ``rev`` stays, so its flags do). Like
``fit-cards``: every ``cards.json`` is copied to ``backups/`` first, one run
per data dir, and a write waits while a learner's reply is in flight. A card
that changed or got a drawing meanwhile is left alone. Claude unavailable: the
run stops; the next one takes only the cards still without a drawing.
``--new`` (``tutor-draw.timer``): only cards never asked before (``draw_ledger``).
"""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
import fcntl
import json
import logging
from pathlib import Path
import re
import shutil
import subprocess
import sys
from typing import TYPE_CHECKING, Any, Final

from tutor import card_visual, figure, shader
from tutor.curriculum import card_ops, draw_ledger
from tutor.curriculum.context import Context
from tutor.curriculum.deck_source import DEFAULT_SUBJECT
from tutor.curriculum.errors import BAD_REQUEST, CLAUDE_UNAVAILABLE, RequestError
from tutor.curriculum.fit_cards import backup, idle
from tutor.curriculum.subject_store import LOCK
from tutor.prompt_rules_tail import FIGURE_SPEC, SHADER_SPEC
from tutor.store import Store, data_dir

if TYPE_CHECKING:
    from collections.abc import Callable, Iterator

    from tutor.curriculum.records import CardRec

    Wait = Callable[[Context], None]

LOCK_FILE: Final = "draw-cards.lock"
BATCH: Final = 6
JOBS: Final = 3
CHANGED: Final = "the card changed meanwhile"
GLSLANG: Final = "glslangValidator"
# As the app runs a shader (``app/lib/session/shader_run.dart`` ``runnable``).
_UNIFORMS: Final = {"u_resolution": "vec2", "u_time": "float", "u_mouse": "vec2"}
_OPEN_LOOP: Final = re.compile(r"\b(while|do)\b|\bfor\s*\([^;)]*;\s*;")
_COMMENT: Final = re.compile(r"//[^\n]*|/\*.*?\*/", re.DOTALL)
_logger = logging.getLogger(__name__)

SCHEMA: Final = {
    "type": "object",
    "properties": {
        "cards": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "id": {"type": "string"},
                    "side": {"type": "string", "enum": list(card_visual.SIDES)},
                    "figure": {"anyOf": [figure.SCHEMA, {"type": "null"}]},
                    "shader": {"anyOf": [shader.SCHEMA, {"type": "null"}]},
                },
                "required": ["id", "side", "figure", "shader"],
                "additionalProperties": False,
            },
        }
    },
    "required": ["cards"],
    "additionalProperties": False,
}
SYSTEM: Final = f"""\
You draw for the study cards of one learner. Every card you are given gets one \
drawing that makes its answer click at a glance and stay in memory: `figure`, or \
`shader` when the card is about something computed per pixel (exactly one of the two, \
the other null). There is always something to draw: the shape itself, the curve, the \
data before and after, the memory layout, the steps as boxes joined by arrows, two \
quantities side by side, a timeline.

What makes a drawing good:
- It shows THIS card's idea with concrete values, not a decoration or a logo.
- One idea, 3 to 14 items, much empty space. It is read on a phone, about 320 px \
wide and 200 px high: labels of 1-3 words, at most 8 of them, none on top of another \
or of a line, and none cut off at the edge: keep every label at least 15% of the \
width away from the left and right edge of the window. A `text` is centred on its \
point; a box is a "polygon" with `fill` and a "text" in its middle, wide enough for \
its words (a letter takes 2.5% of the window's width, and leave a letter free on \
each side).
- Colour means something: one colour for the thing the card is about, grey for the rest.
- A slider or `u_mouse` only when dragging teaches the answer; the first picture \
already shows it.
- Boxes and steps: `axes` false. Graphs and charts: `axes` true, a window that just \
holds the data.
- It is true: check each number and each direction against the card.

`side`: "back" (shown with the answer) nearly always. "front" only when the drawing \
poses the question and neither it, its labels nor its title give the answer away.
`title`: one short sentence saying what to see, plain text.
One drawing takes at most {card_visual.MAX_BYTES} bytes of JSON.

{FIGURE_SPEC}

{SHADER_SPEC} On a card keep it under 1500 characters.

Return one entry in `cards` for every card, with its `id`."""


@dataclass(frozen=True)
class Batch:
    """The cards of one call: one subject, all taught or all not."""

    subject: str
    ids: tuple[str, ...]


def waiting(ctx: Context, subject: str, *, redo: bool = False) -> list[str]:
    """The live cards without a drawing (``redo``: all), in teaching order."""
    plan = ctx.subjects.plan(subject)
    place = {m.id: n for n, m in enumerate(plan.modules)} if plan else {}
    found = [
        (place.get(rec.module, len(place)), rec.order, cid)
        for cid, rec in ctx.subjects.cards(subject).items()
        if not rec.suspended and (redo or not rec.visual)
    ]
    return [cid for *_, cid in sorted(found)]


def batches(ctx: Context, only: str | None, *, redo: bool = False) -> list[Batch]:
    """Every call to make: untaught cards first, archived subjects last."""
    live, every = ctx.subjects.subjects(), ctx.subjects.subjects(archived=True)
    if only is not None and only not in every:
        msg = f"unknown subject {only!r}"
        raise RequestError(BAD_REQUEST, msg)
    folded = ctx.fold()
    by_hand = set(Store(ctx.data_dir).progress()["cards_done"])
    out: dict[tuple[bool, bool], list[Batch]] = {}
    for subject in [only] if only else every:
        done = folded.taught_ids(subject)
        done |= by_hand if subject == DEFAULT_SUBJECT else set()
        ids = waiting(ctx, subject, redo=redo)
        for taught in (False, True):
            part = [c for c in ids if (c in done) == taught]
            out.setdefault((subject not in live, taught), []).extend(
                Batch(subject, tuple(part[n : n + BATCH]))
                for n in range(0, len(part), BATCH)
            )
    return [batch for key in sorted(out) for batch in out[key]]


def compile_error(source: str) -> str:
    """Why the app cannot run ``source`` ("": it can, or no compiler here)."""
    code = _COMMENT.sub("", source)
    if _OPEN_LOOP.search(code):
        return "loops must be `for` with a constant end"
    tool = shutil.which(GLSLANG)
    if tool is None:
        return ""
    head = ["#version 100", "precision highp float;"]
    head += [
        f"uniform {kind} {name};"
        for name, kind in _UNIFORMS.items()
        if not re.search(rf"uniform\s+\w+(\s+\w+)?\s+{name}\b", code)
    ]
    ran = subprocess.run(
        [tool, "--stdin", "-S", "frag"],
        input="\n".join([*head, source]),
        capture_output=True,
        text=True,
        check=False,
        timeout=30,
    )
    errors = [ln for ln in ran.stdout.splitlines() if ln.startswith("ERROR:")]
    return "; ".join(errors[:3]) if ran.returncode else ""


def judged(raw: dict[str, Any]) -> tuple[dict[str, Any], list[str]]:
    """The drawing to store ({}: refused) and what was wrong with it."""
    found, wrong = card_visual.check(raw)
    if not found and not wrong:
        wrong = ["no drawing"]
    if found and "shader" in found:
        error = compile_error(found["shader"]["source"])
        if error:
            return {}, [f"the shader does not run: {error}"]
    return found, wrong


def _shown(cid: str, rec: CardRec) -> str:
    """One card as the model reads it."""
    keys = ("front", "back", "code", "mnemonic", "excerpt")
    said = {key: value for key in keys if (value := getattr(rec, key))}
    return json.dumps({"id": cid, **said}, ensure_ascii=False)


def _ask(
    ctx: Context, about: str, cards: dict[str, CardRec], why: dict[str, str]
) -> tuple[dict[str, dict[str, Any]], dict[str, str]]:
    """One call: the good drawings, and why each other card has none."""
    lines = [about, *(_shown(cid, rec) for cid, rec in cards.items())]
    if why:
        lines.append("Your last drawings of these cards were refused; draw them anew:")
        lines += [f"{cid}: {reason}" for cid, reason in why.items()]
    answer = ctx.draft(SYSTEM, "\n".join(lines), SCHEMA)
    good: dict[str, dict[str, Any]] = {}
    bad = dict.fromkeys(cards, "it was missing from your answer")
    for raw in answer.get("cards") or []:
        cid = raw.get("id") if isinstance(raw, dict) else None
        if cid not in cards:
            continue
        found, wrong = judged(raw)
        if found:
            good[cid] = found
            bad.pop(cid, None)
        elif cid in bad:
            bad[cid] = "; ".join(wrong)
    return good, bad


def draw_batch(
    ctx: Context, batch: Batch, wait: Wait = idle, *, redo: bool = False
) -> tuple[list[str], dict[str, str]]:
    """Draw and store ``batch``; the ids drawn, and why the others were not."""
    was = ctx.subjects.cards(batch.subject)
    asked = {cid: was[cid] for cid in batch.ids if cid in was}
    meta, plan = ctx.subjects.need_meta(batch.subject), ctx.subjects.plan(batch.subject)
    titles = {m.id: m.title for m in plan.modules} if plan else {}
    topics = {titles.get(rec.module, rec.module): None for rec in asked.values()}
    about = f"Subject: {meta.title}. Topics: {'; '.join(topics)}. The cards:"
    good, bad = _ask(ctx, about, asked, {})
    if bad:
        again, bad = _ask(ctx, about, {cid: asked[cid] for cid in bad}, bad)
        good |= again
    wait(ctx)
    with LOCK:  # re-read: the live server may have written meanwhile
        now = ctx.subjects.cards(batch.subject)
        for cid in list(good):
            rec = now.get(cid)
            if rec is None or rec.rev != asked[cid].rev or (rec.visual and not redo):
                bad[cid] = CHANGED
                del good[cid]
        if good:
            card_ops.draw(ctx, batch.subject, good)
    refused = [cid for cid, why in bad.items() if why != CHANGED]
    draw_ledger.note(ctx, batch.subject, [*good, *refused])
    return list(good), bad


def _run_all(
    ctx: Context, todo: list[Batch], jobs: int, wait: Wait, *, redo: bool
) -> Iterator[str]:
    """Draw every batch, ``jobs`` at a time; a line per batch as it ends."""
    with ThreadPoolExecutor(jobs) as pool:
        futures = [pool.submit(draw_batch, ctx, b, wait, redo=redo) for b in todo]
        for batch, future in zip(todo, futures, strict=True):
            try:
                drawn, bad = future.result()
            except RequestError as err:
                if err.code != CLAUDE_UNAVAILABLE:  # this batch only
                    yield f"{batch.subject}: failed: {', '.join(batch.ids)}: {err}"
                    continue
                pool.shutdown(wait=False, cancel_futures=True)
                raise
            why = "".join(f"\n  {cid}: {reason}" for cid, reason in bad.items())
            yield f"{batch.subject}: {len(drawn)} drawn, {len(bad)} not{why}"


def _picked(todo: list[Batch], ids: str, limit: int, asked: set[str]) -> list[Batch]:
    """``todo`` cut to the ``ids`` (a,b,c), not ``asked``, at most ``limit`` cards."""
    want, out, left = {i for i in ids.split(",") if i}, [], limit
    for batch in todo:
        kept = [cid for cid in batch.ids if not want or cid in want]
        kept = [cid for cid in kept if f"{batch.subject}/{cid}" not in asked]
        if limit:
            kept = kept[:left]
            left -= len(kept)
        if kept:
            out.append(Batch(batch.subject, tuple(kept)))
    return out


def main(
    argv: list[str],
    make: Callable[[Path], Context] = Context,
    wait: Wait = idle,
) -> int:
    """CLI entry (``__main__.TOOLS``): 0 when no asked card is left undrawn."""
    parser = argparse.ArgumentParser(
        prog="python -m tutor draw-cards", description=__doc__
    )
    parser.add_argument("--subject", default=None, help="only this subject")
    parser.add_argument("--ids", default="", help="only these cards, a,b,c")
    parser.add_argument("--limit", type=int, default=0, help="at most N cards")
    parser.add_argument("--jobs", type=int, default=JOBS, help="calls at once")
    parser.add_argument("--redo", action="store_true", help="also the drawn ones")
    parser.add_argument("--new", action="store_true", help="only never asked ones")
    parser.add_argument("--dry-run", action="store_true", help="only report")
    parser.add_argument("--data", type=Path, default=None, help="data dir")
    args = parser.parse_args(argv)
    ctx = make(args.data or data_dir())
    try:
        every = batches(ctx, args.subject, redo=args.redo)
        before = draw_ledger.asked(ctx) if args.new else set()
        todo = _picked(every, args.ids, args.limit, before)
        asked = sum(len(b.ids) for b in todo)
        if args.dry_run:
            for batch in todo:
                print(f"{batch.subject}: {', '.join(batch.ids)}")
            print(f"dry run, nothing written: {asked} to draw")
            return 0
        with (ctx.data_dir / LOCK_FILE).open("w") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except OSError:
                msg = f"another draw-cards run holds {ctx.data_dir / LOCK_FILE}"
                raise RequestError(BAD_REQUEST, msg) from None
            draw_ledger.note_drawn(ctx)
            if not todo:
                print("no card to draw")
                return 0
            saved = backup(ctx, sorted({b.subject for b in todo}), "draw-cards")
            print(f"backed up cards.json to {saved}", flush=True)
            for line in _run_all(ctx, todo, args.jobs, wait, redo=args.redo):
                print(line, flush=True)
    except RequestError as err:
        _logger.warning("draw-cards stopped: %s", err.message)
        print(f"stopped: {err.message}", file=sys.stderr)
        return 2
    left = sum(len(waiting(ctx, s)) for s in {b.subject for b in todo})
    print(f"{asked} asked; {left} without a drawing in these subjects")
    return 1 if left and not args.new else 0
