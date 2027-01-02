"""What the Python card sources, paths, scopes and gates say about a folder."""

import json
import logging
import marshal
from pathlib import Path
import sys

from tutor import gating
from tutor.cards import CardError
from tutor.curriculum import card_rules, paths, plan_context, subject_store
from tutor.curriculum import source as sources
from tutor.curriculum.context import Context
from tutor.curriculum.deck_source import DeckSource
from tutor.curriculum.errors import RequestError
from tutor.curriculum.eventlog import EventLog
from tutor.store import Store

_logger = logging.getLogger(__name__)
_read = EventLog.read
_known = {}


def read_once(log):
    """The events of ``log``, parsed again only when its bytes change.

    Every pick reads the whole log: that was half of the time of this script.
    """
    text = log.path.read_bytes() if log.path.is_file() else b""
    if _known.get("text") != text:
        _known.update(text=text, events=_read(log))
    return [dict(event) for event in _known["events"]]


EventLog.read = read_once
_fold = Context.fold
_folded = {}


def fold_once(ctx):
    """The fold of the log, made again only when its bytes change.

    Every pick folds the whole log, which has thousands of reviews.
    """
    path = ctx.log.path
    text = path.read_bytes() if path.is_file() else b""
    if _folded.get("text") != text:
        _folded.update(text=text, fold=_fold(ctx))
    return _folded["fold"]


Context.fold = fold_once
_read_json = subject_store.read_json
_files = {}


def read_json_once(path, default):
    """The JSON of ``path``, parsed again only when its bytes change.

    Each answer reads all subjects, and ``marshal`` copies faster than JSON parses.
    """
    if not path.is_file():
        return default
    text = path.read_bytes()
    if path not in _files or _files[path][0] != text:
        _files[path] = (text, marshal.dumps(_read_json(path, default)))
    return marshal.loads(_files[path][1])


subject_store.read_json = read_json_once


def said(ask):
    """What ``ask`` gives, or how it refuses."""
    try:
        return ask()
    except RequestError as err:
        _logger.warning("refused: %s", err)
        return [err.code, str(err), err.extra]
    except (ValueError, CardError) as err:
        _logger.warning("refused: %s", err)
        return ["bad_request", str(err), {}]


def model(system, prompt, schema):
    """A path for the card of ``prompt``, made from its text."""
    card = json.loads(prompt.rsplit("Cards:\n", 1)[1])[0]
    _calls.append([system, prompt, schema])
    if card["id"].endswith("2"):
        return {"paths": [{"id": "other", "opening": "a"}]}
    return {
        "paths": [
            "none",
            {
                "id": card["id"],
                "opening": f"  Why\n {card['front']} ",
                "probes": ["a  b", "", 3, None, "c", "d"],
                "misconception": None,
                "correction": "ż" * 500,
                "hints": "no list",
                "pass_criterion": card["back"],
                "typed_follow_up": False if card["id"].endswith("1") else None,
            },
        ]
    }


_calls = []


def about(ctx, store, name):
    """Everything read from one subject, then what each write leaves."""
    src = said(lambda: sources.source_for(store, ctx, name))
    if isinstance(src, list):
        return src
    cards = said(src.cards)
    ids = [c.id for c in cards] if cards and hasattr(cards[0], "id") else []
    some = ids[:: max(1, len(ids) // 6)]  # each answer folds the whole log
    plan = ctx.subjects.plan(name)
    few = plan.modules[:: max(1, len(plan.modules) // 4)]
    found = ctx.subjects.cards(name)
    meta = ctx.subjects.need_meta(name)
    skip = ids[0] if ids else ""
    done = said(src.done)
    out = {
        "cards": ids or cards,
        "topics": [c.topic.title for c in cards] if ids else [],
        "done": {k: v["session"] for k, v in done.items()},
        "waived": sorted(src.waived()),
        "next": said(lambda: src.pick(None).id),
        "skip": said(lambda: src.pick(None, skip).id),
        "picks": [said(lambda c=c: src.pick(c).id) for c in some],
        "opened": [
            said(lambda c=c: src.pick(c, opened=plan.modules[0].id).id) for c in some
        ],
        "only": [said(lambda m=m: src.pick(None, module=m.id).id) for m in few],
        "hold": [said(lambda c=c: src.hold_new(c)) for c in some],
        "scopes": [plan_context.Scope(meta, m, plan).about() for m in plan.modules],
        "ids": [plan_context.module_ids(plan, m) for m in plan.modules],
        "misplaced": [
            plan_context.misplaced(plan, m, o.id)
            for m in plan.modules
            for o in plan.modules
        ],
        "deck": [
            list(plan_context.in_deck(plan, m, found, {skip})) for m in plan.modules
        ],
        "raw": [card_rules.raw(c, r) for c, r in found.items()],
        "check": said(
            lambda: card_rules.check_set(found, {m.id: m for m in plan.modules})
        ),
        "listing": gating.listing(cards, set(done)) if ids else [],
        "gates": [said(lambda c=c: gating.pick(cards, set(done), c).id) for c in some],
        "gate": said(lambda: gating.pick(cards, set(done), None).id),
    }
    out["stale"] = [paths.stale(ctx, name, m.id) for m in plan.modules]
    out["made"] = [paths.write(ctx, name, m.id) for m in plan.modules]
    out["paths"] = [src.path(c) for c in ids[:40]]
    out["marks"] = [said(lambda c=c: src.mark(c, "s-1", done=True)) for c in ids[:3]]
    out["unmarks"] = [said(lambda c=c: src.mark(c, "s-1", done=False)) for c in ids[:1]]
    out["new"] = src.master(["a", "b", "a"], "c", "s-1")
    out["new"] += src.master(["b", "c"], "c", "s-1")
    out["mastered"] = src.mastered()
    out["after"] = {k: v["session"] for k, v in src.done().items()}
    return out


def answer(job):
    """Each subject, the folder after all writes, and the old deck."""
    root = Path(job["root"])
    store = Store(root)
    ctx = Context(root, clock=lambda: job["now"], draft=model, device="pc")
    out = {"subjects": {}}
    pending = paths.pending(ctx)
    at, of = job["shard"]
    for name in [*ctx.subjects.subjects(archived=True), "no-such"][at::of]:
        out["subjects"][name] = about(ctx, store, name)
    out["pending"] = [pending, paths.pending(ctx)]
    out["calls"] = sorted(_calls, key=lambda call: call[1])
    out["progress"] = sorted(store.progress()["cards_done"])
    deck = DeckSource(store)
    first = deck.cards()[0].id
    out["old"] = {
        "cards": len(deck.cards()),
        "slots": deck.profile.to_json(),
        "next": deck.pick(None).id,
        "skip": deck.pick(None, first).id,
        "picks": [said(lambda c=c: deck.pick(c.id).id) for c in deck.cards()],
        "gone": said(lambda: deck.pick("gone")),
    }
    return out


json.dump(answer(json.load(sys.stdin)), sys.stdout)
