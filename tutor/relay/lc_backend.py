# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The two seams of the problem coach: the coach program and the code runner.

Handlers only call :func:`coach` and :func:`runner`; tests :func:`install`
fakes. The real adapters below are the one place that knows the calls of the
``leetcode-coach`` program (:mod:`tutor.coach_program`); ``lc_runner`` knows
the runner's libraries.
"""

from __future__ import annotations

from dataclasses import dataclass, field
import datetime as dt
from typing import TYPE_CHECKING, Any, cast

from tutor.coach_program import call, command
from tutor.relay import lc_runner
from tutor.relay.lc_protocol import ALGO_LANGS, SQL_LANGS
from tutor.store import data_dir

if TYPE_CHECKING:
    from collections.abc import Callable

    from tutor.coach_program import Ask

type Json = Any
type Runner = Callable[[str, str, str, str], dict[str, Any]]
type Verdict = tuple[str, tuple[str, ...]]
type Toolbox = tuple[list[dict[str, Any]], dict[str, str]]
APKG_ONLY = "Anki desktop not open"  # the program's line without Anki


@dataclass(frozen=True)
class Problem:
    """A fetched problem; ``kind`` is ``sql`` or ``algo``."""

    slug: str
    title: str
    difficulty: str
    statement_md: str
    starter: dict[str, str] = field(default_factory=dict)
    kind: str = "algo"

    @property
    def langs(self) -> tuple[str, ...]:
        """The languages of this kind of problem; the first is the default."""
        return SQL_LANGS if self.kind == "sql" else ALGO_LANGS


@dataclass(frozen=True)
class Coach:
    """The ``leetcode-coach`` program as blocking callables.

    ``fetch`` raises ``LookupError`` (premium or unknown) or ``OSError``;
    ``append_entry`` raises ``ValueError`` with the reason; ``check_req``
    returns (``pass|incomplete|unverified``, missing properties); ``toolbox``
    returns (entries of name, aliases, properties; property vocabulary).
    """

    fetch: Callable[[str], Problem]
    system_prompt: Callable[[str], str]
    check_req: Callable[[str, str, Ask], Verdict]
    leaked: Callable[[str, list[str]], list[str]]
    toolbox: Callable[[], Toolbox]
    append_entry: Callable[[str, list[str], list[str]], None]
    deliver_anki: Callable[[list[dict[str, str]]], str]
    log: Callable[..., None]
    clusters: Callable[[], list[dict[str, Any]]]
    due: Callable[[], list[dict[str, Any]]]


def _own_toolbox() -> str:
    """The file of the entries kuhy confirmed in the tutor.

    The coach adds them to its own toolbox at each call. Its own file is in
    git and a changed one stops its deploy, so the tutor's entries live here.
    """
    return str(data_dir() / "lc_toolbox.json")


def _verdict(statement: str, text: str, ask: Ask) -> Verdict:
    args = {"statement": statement, "text": text, "own": _own_toolbox()}
    got = call("check", args, ask)
    return got["verdict"], tuple(got["missing"])


def _leaked(reply: str, said: list[str]) -> list[str]:
    args = {"reply": reply, "said": said, "own": _own_toolbox()}
    return cast("list[str]", call("leaked", args))


def _toolbox() -> Toolbox:
    box = call("toolbox", {"own": _own_toolbox()})
    return box["entries"], box["properties"]


def _append(name: str, aliases: list[str], properties: list[str]) -> None:
    entry = {"name": name, "aliases": aliases, "properties": properties}
    call("add", {**entry, "own": _own_toolbox()})


def _log(slug: str, event: str, **fields: object) -> None:
    call("log", {"slug": slug, "event": event, "fields": fields})


def _due_ms(day: str) -> int:
    midnight = dt.datetime.fromisoformat(day).replace(tzinfo=dt.UTC)
    return int(midnight.timestamp() * 1000)


def _due() -> list[dict[str, Any]]:
    return [
        {"slug": r["slug"], "title": r["slug"], "due_ms": _due_ms(r["due"])}
        for r in call("due")
    ]


def make_coach() -> Coach:
    """The real :class:`Coach` over the ``leetcode-coach`` program."""
    return Coach(
        fetch=lambda problem: Problem(**call("fetch", {"problem": problem})),
        system_prompt=lambda text: str(call("prompt", {"statement": text})),
        check_req=_verdict,
        leaked=_leaked,
        toolbox=_toolbox,
        append_entry=_append,
        deliver_anki=lambda cards: str(call("cards", {"cards": cards})),
        log=_log,
        clusters=lambda: cast("list[dict[str, Any]]", call("clusters")),
        due=_due,
    )


_ACTIVE: dict[str, object] = {}


def install(coach_impl: Coach | None, runner_impl: Runner | None) -> None:
    """Use these backends (tests); ``None`` restores the real adapters."""
    _ACTIVE.clear()
    if coach_impl is not None:
        _ACTIVE["coach"] = coach_impl
    if runner_impl is not None:
        _ACTIVE["runner"] = runner_impl


def coach() -> Coach:
    """The coach, or ``worker_error`` when its program is missing."""
    if "coach" not in _ACTIVE:
        command()
        _ACTIVE["coach"] = make_coach()
    return cast("Coach", _ACTIVE["coach"])


def runner() -> Runner:
    """The code runner (the real one is ``lc_runner.run``)."""
    return cast("Runner", _ACTIVE.get("runner", lc_runner.run))
