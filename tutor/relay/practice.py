# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``practice_open`` / ``_turn`` / ``_run`` (``DOCS-contract-practice.md``).

A practice task on one module: a scenario, a task on one of kuhy's repos or
a runnable lab. Open writes the task (one or two model calls) unless one is open;
a turn is one model call that judges kuhy's answer; a run is the lab's
script in the ``code_runner`` sandbox, no model. Nothing here writes the
event log, a card or a credit row.
"""

from __future__ import annotations

import asyncio
import logging
from typing import TYPE_CHECKING, Any, Final

import code_runner as cr

from tutor.curriculum.modelcall import ask_or_local, ask_repeat
from tutor.practice import material, repos, store, task, turn
from tutor.relay.errors import RequestError

if TYPE_CHECKING:
    from tutor.curriculum.context import Context
    from tutor.curriculum.records import Module
    from tutor.practice.store import State
    from tutor.relay.context import RequestContext

_logger = logging.getLogger(__name__)
MAX_FILES_CHARS: Final = 30000
MAX_STREAM: Final = 4000


def _bad(msg: str) -> RequestError:
    return RequestError(msg, code="bad_request")


def _target(cur: Context, subject: str, module: str) -> Module:
    """The plan's module, refused unless it holds a live card."""
    plan = cur.subjects.plan(subject)
    found = plan.module(module) if plan else None
    live = any(
        c.module == module and not c.suspended
        for c in cur.subjects.cards(subject).values()
    )
    if found is None or not live:
        msg = f"{subject} has no module {module!r} with cards"
        raise _bad(msg)
    return found


def _repos() -> list[dict[str, str]]:
    return [{"name": r.name, "last": r.last} for r in repos.listing()]


def _shown(pid: str, state: State, module: Module) -> dict[str, Any]:
    return {
        "practice_id": pid,
        "subject": state["subject"],
        "module": state["module"],
        "module_title": module.title,
        "kind": state["kind"],
        "repo": state.get("repo"),
        "status": state["status"],
        "task": state["task"],
        "thread": state["thread"],
        "code": state.get("code") or state["task"]["starter"],
        "last_run": state.get("last_run"),
        "files": list(state.get("files", {})),
        "passed": store.passed(state["subject"], state["module"]),
        "repos": _repos(),
    }


def _files(repo: str, wanted: list[str]) -> dict[str, str]:
    """The writer's files that the reader accepts, within the total cap."""
    kept: dict[str, str] = {}
    for rel in wanted:
        try:
            body = repos.read_file(repo, rel)
        except repos.RepoError as err:
            _logger.warning("practice file %s:%s left out: %s", repo, rel, err)
            continue
        if sum(map(len, kept.values())) + len(body) <= MAX_FILES_CHARS:
            kept[rel] = body
    return kept


def _write(cur: Context, body: dict[str, Any], module: Module) -> task.Task | str:
    """A new task, or the writer's reason it does not fit.

    One model call; a second one when a step is missing or too long.
    """
    kind, repo = body["kind"], body.get("repo") or ""
    try:
        snap = repos.snapshot(repo) if repo else ""
    except repos.RepoError as err:
        raise _bad(str(err)) from err
    about = f"Subject: {body['subject']}\nModule: {module.title}. {module.summary}"
    found = material.gather(cur, body["subject"], module.id).text()
    ask = task.prompt(about, found, snap)
    wrong = ""
    for _ in range(2):
        written = task.parse(ask_repeat(task.system(kind), ask, task.SCHEMA), kind)
        wrong = "" if isinstance(written, str) else task.steps_wrong(written.brief_md)
        if not wrong:
            return written
        _logger.warning("practice task written again: %s", wrong)
        ask += f"\n\nYour last draft was refused. {wrong}"
    msg = f"the written task was refused twice: {wrong}"
    raise RequestError(msg, code="worker_error", retry=True)


def _open(cur: Context, body: dict[str, Any], now_ms: int) -> dict[str, Any]:
    subject, mid, kind = body["subject"], body["module"], body["kind"]
    module = _target(cur, subject, mid)
    if body.get("repo") and kind != "own_code":
        msg = "only an own_code task takes a repo"
        raise _bad(msg)
    found = store.open_task(subject, mid, kind)
    if found and not body.get("new"):
        return _shown(*found, module)
    if kind == "own_code" and not body.get("repo"):
        return {"needs_repo": True, "repos": _repos()}
    written = _write(cur, body, module)
    if isinstance(written, str):
        return {"unfit": written}
    if found:
        found[1]["status"] = store.SKIPPED
        store.save(*found, now_ms)
    repo = body.get("repo") or None
    pid = store.new_id()
    state: State = {"subject": subject, "module": mid, "kind": kind, "repo": repo}
    state.update(status=store.OPEN, task=written.as_json(), thread=[], code="")
    state.update(files=_files(repo, written.files) if repo else {}, last_run=None)
    state["created_ms"] = now_ms
    store.save(pid, state, now_ms)
    return _shown(pid, state, module)


async def practice_open(ctx: RequestContext) -> dict[str, Any]:
    """Resume the open task of (subject, module, kind), else write one."""
    now_ms = int(ctx.now() * 1000)
    return await asyncio.to_thread(_open, ctx.engine.ctx, ctx.body, now_ms)


def _task(pid: str) -> State:
    state = store.load(pid)
    if state is None:
        msg = f"unknown practice task {pid!r}"
        raise _bad(msg)
    return state


def _attach(
    state: State, attach: dict[str, str] | None
) -> tuple[str, dict[str, Any] | None]:
    """The attached file or commit as text, and what the result says of it."""
    if attach is None:
        return "", None
    if state["kind"] != "own_code":
        msg = "only an own_code task takes an attachment"
        raise _bad(msg)
    repo = attach["repo"]
    try:
        if "path" in attach:
            text = repos.read_file(repo, attach["path"])
        else:
            text = repos.read_commit(repo, attach["commit"])
    except repos.RepoError as err:
        raise _bad(str(err)) from err
    what = {k: v for k, v in attach.items() if k in {"repo", "path", "commit"}}
    return text, {**what, "chars": len(text)}


def _turn(cur: Context, body: dict[str, Any], now_ms: int) -> dict[str, Any]:
    pid, text = body["practice_id"], body["text"]
    state = _task(pid)
    _target(cur, state["subject"], state["module"])
    attached_text, attached = _attach(state, body.get("attach"))
    found = material.gather(cur, state["subject"], state["module"]).text()
    prompt = turn.prompt(state, found, text, attached_text)
    raw, _ = ask_or_local(turn.SYSTEM, prompt, turn.SCHEMA)
    reply, verdict = str(raw.get("reply_md") or ""), turn.verdict(raw)
    mine = text
    if attached:
        where = attached.get("path") or attached.get("commit")
        mine = f"{text}\n\n`{attached['repo']}:{where}`"
    state["thread"] += [{"mine": True, "md": mine}, {"mine": False, "md": reply}]
    if verdict == "pass" and state["status"] == store.OPEN:
        state.update(status=store.PASSED, passed_ms=now_ms)
    store.save(pid, state, now_ms)
    return {
        "reply_md": reply,
        "verdict": verdict,
        "status": state["status"],
        "attached": attached,
        "passed": store.passed(state["subject"], state["module"]),
    }


async def practice_turn(ctx: RequestContext) -> dict[str, Any]:
    """Answer the task (maybe with an attachment): the reply and verdict."""
    now_ms = int(ctx.now() * 1000)
    return await asyncio.to_thread(_turn, ctx.engine.ctx, ctx.body, now_ms)


def _run(body: dict[str, Any], now_ms: int) -> dict[str, Any]:
    pid, code = body["practice_id"], body["code"]
    state = _task(pid)
    if state["kind"] != "lab":
        msg = "only a lab runs code"
        raise _bad(msg)
    try:
        done = cr.run_script(code)
    except cr.RunnerError as err:
        _logger.warning("practice lab sandbox failed: %s", err)
        msg = f"the lab sandbox cannot run: {err}"
        raise RequestError(msg, code="worker_error") from err
    run = {
        "ok": done.returncode == 0 and not done.timed_out,
        "returncode": done.returncode,
        "timed_out": done.timed_out,
        "ms": round(done.ms),
        "stdout": done.stdout[-MAX_STREAM:],
        "stderr": done.stderr[-MAX_STREAM:],
    }
    state.update(code=code, last_run=run)
    store.save(pid, state, now_ms)
    return run


async def practice_run(ctx: RequestContext) -> dict[str, Any]:
    """Run the lab's code in the sandbox; keep the code and the output."""
    now_ms = int(ctx.now() * 1000)
    return await asyncio.to_thread(_run, ctx.body, now_ms)
