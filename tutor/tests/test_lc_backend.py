# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
from __future__ import annotations

from types import SimpleNamespace
from typing import Any

import pytest

from tutor.relay import lc_backend as b
from tutor.relay import lc_runner
from tutor.relay.errors import RequestError
from tutor.relay.lc_libs import lib
from tutor.store import data_dir
from tutor.tests import _fake_coach as fake


class BoomError(Exception):
    pass


def ns(**kwargs: Any) -> SimpleNamespace:
    return SimpleNamespace(**kwargs)


def fake_runner_libs(monkeypatch: pytest.MonkeyPatch, **libs: Any) -> None:
    monkeypatch.setattr(lc_runner, "lib", lambda name: libs[name])


def test_lib_imports_an_installed_package() -> None:
    assert lib("json").__name__ == "json"
    with pytest.raises(RequestError, match="nothing_here"):
        lib("nothing_here.sub")


def case(n: int, ok: bool, error: str | None = None) -> SimpleNamespace:
    return ns(n=n, ok=ok, input={"a": 1}, expected=[1], actual=[2], error=error)


def test_algo_runner_maps_code_runner_results(monkeypatch: pytest.MonkeyPatch) -> None:
    seen: dict[str, Any] = {}

    def run(lang: str, code: str, starter: str, examples: list[Any]) -> list[Any]:
        seen["args"] = (lang, code, starter, examples)
        if code == "crash":
            msg = "no entry point"
            raise BoomError(msg)
        return [case(1, True), case(2, False), case(3, False, "TimeLimitExceeded")]

    cr = ns(
        parse_examples=lambda text: [text] if "Input" in text else [],
        run=run,
        RunnerError=BoomError,
    )
    fake_runner_libs(monkeypatch, code_runner=cr)
    assert lc_runner.run("python3", "x", "plain", "def f(): ...") == {
        "ok": True,
        "no_examples": True,
        "examples": [],
    }
    got = lc_runner.run("python3", "x", "Input", "def f(): ...")
    assert got["examples"][0] == {
        "n": 1,
        "ok": True,
        "input": '{"a": 1}',
        "expected": "[1]",
    }
    assert got["examples"][1]["got"] == "[2]"
    assert got["examples"][2]["error"] == "TimeLimitExceeded"
    assert seen["args"][2] == "def f(): ..."
    bad = lc_runner.run("python3", "crash", "Input", "")
    assert (bad["ok"], bad["error"]) == (False, "no entry point")


def test_sql_runner_maps_run_problem_results(monkeypatch: pytest.MonkeyPatch) -> None:
    from sql_drills import RunResult

    calls: list[str] = []

    class NoExamplesError(Exception):
        pass

    def ensure(dialect: str) -> None:
        calls.append(dialect)

    def run_problem(statement: str, code: str, dialect: str) -> list[Any]:
        if code == "none":
            raise NoExamplesError
        if code == "down":
            msg = "docker"
            raise BoomError(msg)
        ok = RunResult(True, None, ["a"], [["1"]], [["1"]], True)
        bad = RunResult(False, "ERROR: column", [], [], [["1"]], False)
        wrong = RunResult(True, None, ["a"], [["2"]], [["1"]], False)
        if code == "wrong":
            return [wrong]
        return [ok, bad] if code == "mixed" else [ok]

    sd = ns(
        ensure_running=ensure,
        run_problem=run_problem,
        NoExamplesError=NoExamplesError,
        EngineError=BoomError,
        DialectError=BoomError,
        ProblemUnavailableError=BoomError,
    )
    fake_runner_libs(monkeypatch, sql_drills=sd)
    assert lc_runner.run("mysql", "none", "st", "")["no_examples"] is True
    with pytest.raises(RuntimeError, match="docker"):
        lc_runner.run("postgresql", "down", "st", "")
    fine = lc_runner.run("postgresql", "ok", "st", "")
    assert (fine["ok"], fine["examples"][0]["n"]) == (True, 1)
    mixed = lc_runner.run("mysql", "mixed", "st", "")
    assert mixed["ok"] is False
    assert mixed["error"] == "ERROR: column"
    assert [e["ok"] for e in mixed["examples"]] == [True, False]
    assert calls == ["mysql", "postgresql", "postgresql", "mysql"]
    wrong = lc_runner.run("mysql", "wrong", "st", "")
    assert (wrong["ok"], wrong["examples"][0]["ok"]) == (True, False)


PROBLEM = {
    "slug": "two-sum",
    "title": "Two Sum",
    "difficulty": "easy",
    "statement_md": "body",
    "starter": {"python3": "def f(): ..."},
    "kind": "algo",
}


def test_coach_adapter() -> None:
    entry = {"name": "XOR", "aliases": ["^"], "properties": ["p"]}
    box = {"entries": [entry], "properties": {"p": "meaning"}}
    clusters = [{"name": "bits", "problems": ["missing-number"]}]
    question = {"system": "s", "prompt": "p", "schema": {}}
    results = {
        "fetch": PROBLEM,
        "prompt": "skill|st",
        "leaked": ["XOR"],
        "toolbox": box,
        "add": entry,
        "cards": "done",
        "log": None,
        "clusters": clusters,
        "due": [{"slug": "a", "due": "2026-11-01"}],
    }
    check = {"verdict": "incomplete", "missing": ["p"]}
    fake.install(
        {name: [{"result": got}] for name, got in results.items()}
        | {"check": [{"ask": question}, {"result": check}]}
    )
    b.install(None, None)
    coach = b.coach()
    assert b.coach() is coach
    assert coach.fetch("two-sum") == b.Problem(
        "two-sum", "Two Sum", "easy", "body", {"python3": "def f(): ..."}, "algo"
    )
    assert coach.system_prompt("st") == "skill|st"
    assert coach.leaked("reply", ["said"]) == ["XOR"]
    assert coach.toolbox() == ([entry], {"p": "meaning"})
    coach.append_entry("n", [], ["p"])
    assert coach.deliver_anki([{"front": "f", "back": "b"}]) == "done"
    coach.log("two-sum", "rung", rung="H1")
    assert coach.clusters() == clusters
    assert coach.due() == [{"slug": "a", "title": "a", "due_ms": 1_793_491_200_000}]
    asked = coach.check_req("st", "req: x", lambda *said: {"said": said})
    assert asked == ("incomplete", ("p",))
    own = str(data_dir() / "lc_toolbox.json")
    assert [(line[0][1], *line[1:]) for line in fake.heard()] == [
        ("fetch", {"problem": "two-sum"}),
        ("prompt", {"statement": "st"}),
        ("leaked", {"reply": "reply", "said": ["said"], "own": own}),
        ("toolbox", {"own": own}),
        ("add", {"name": "n", "aliases": [], "properties": ["p"], "own": own}),
        ("cards", {"cards": [{"front": "f", "back": "b"}]}),
        ("log", {"slug": "two-sum", "event": "rung", "fields": {"rung": "H1"}}),
        ("clusters", {}),
        ("due", {}),
        (
            "check",
            {"statement": "st", "text": "req: x", "own": own},
            {"answer": {"said": ["s", "p", {}]}},
        ),
    ]
    b.install(None, None)


def test_runner_accessor() -> None:
    b.install(None, None)
    assert b.runner() is lc_runner.run
