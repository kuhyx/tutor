# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``practice_open`` / ``practice_turn`` / ``practice_run`` (DOCS-contract-practice.md)."""

from __future__ import annotations

from typing import TYPE_CHECKING, Any

import code_runner as cr
import pytest

from tutor import sources
from tutor.curriculum import modelcall
from tutor.curriculum.context import Context
from tutor.practice import store, task
from tutor.relay import mock_blocks, practice
from tutor.relay.errors import RequestError
from tutor.store import data_dir
from tutor.tests import _lc_support as s
from tutor.tests._cur import card, module, subject
from tutor.tests.test_practice_repos import git, make_repo

if TYPE_CHECKING:
    from pathlib import Path

SUBJ = "design"
URL = "https://www.seangoedecke.com/good-system-design/"
TASK = {
    "fits": True,
    "why": "",
    "title": "Review the queue",
    "brief_md": "A teammate adds Kafka for 10 jobs a day.\n\n1. (10 min) Say why.",
    "criteria": ["Names the simplest thing", ""],
    "starter": "print(1)",
    "files": ["app.py", ".env", "missing.py"],
}


class Model:
    """Scripted answers for the writer (``ask_repeat``) and the grader."""

    def __init__(self) -> None:
        self.replies: list[dict[str, Any]] = []
        self.prompts: list[str] = []

    def __call__(
        self, system: str, prompt: str, schema: dict[str, Any], *_: Any
    ) -> Any:
        self.prompts.append(f"{system}\n---\n{prompt}")
        return self.replies.pop(0)


@pytest.fixture
def cur(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> Context:
    monkeypatch.setattr(sources, "CACHE_DIR", tmp_path / "src-cache")
    sources.seed_text(URL, "Good system design is boring. " * 50)
    ctx = Context(data_dir())
    cards = {"a0": card("a", 0, source=URL), "a1": card("a", 1, source=URL)}
    cards["b0"] = card("b", 0, suspended=True)
    mods = [module("a", status="ready"), module("b", status="ready")]
    subject(ctx, SUBJ, modules=mods, found=cards)
    return ctx


@pytest.fixture
def model(monkeypatch: pytest.MonkeyPatch) -> Model:
    fake = Model()
    monkeypatch.setattr(practice, "ask_repeat", fake)
    monkeypatch.setattr(modelcall, "ask_model", fake)  # behind ask_or_local
    return fake


@pytest.fixture
def repo(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    base = tmp_path / "src"
    monkeypatch.setenv("TUTOR_PRACTICE_ROOT", str(base))
    return make_repo(
        base, "app", {"app.py": b"x = 1\n", ".env": b"T=1", "big.py": b"y" * 20}
    )


def _stored(pid: str) -> store.State:
    state = store.load(pid)
    assert state is not None
    return state


def _open(cur: Context, kind: str = "scenario", **body: Any) -> dict[str, Any]:
    return s.call(
        "practice_open", {"subject": SUBJ, "module": "a", "kind": kind, **body}, cur
    )


def _turn(
    cur: Context, pid: str, text: str = "Keep it simple", **body: Any
) -> dict[str, Any]:
    return s.call("practice_turn", {"practice_id": pid, "text": text, **body}, cur)


@pytest.mark.parametrize("kind", sorted(task.KIND_RULES))
def test_every_kind_asks_for_steps_within_the_limit(kind: str) -> None:
    limit = f"at most {mock_blocks.BLOCK_MINUTES} minutes in the worst case"
    assert mock_blocks.BLOCK_MINUTES == 15
    assert limit in task.system(kind)


@pytest.mark.parametrize(
    ("brief", "wrong"),
    [
        ("Do it.\n1. (15 min) Read.\n 2) (1 min) Write.\n\n1. The notes", ""),
        ("Do it.\n1. Read for (10 min)", "no numbered step"),
        ("1. (10 min) Read.\n2. (20 min) Write.", "says 20 minutes"),
        ("1. (0 min) Read.", "1 to 15"),
    ],
)
def test_the_step_rule(brief: str, wrong: str) -> None:
    found = task.steps_wrong(brief)
    assert wrong in found
    assert bool(found) == bool(wrong)


def test_a_task_with_a_long_step_is_written_again(cur: Context, model: Model) -> None:
    long = {**TASK, "brief_md": "1. (40 min) Do it all."}
    model.replies = [long, TASK]
    assert _open(cur)["task"]["brief_md"] == TASK["brief_md"]
    assert "A step says 40 minutes" in model.prompts[1]
    model.replies = [long, long]
    with pytest.raises(RequestError, match="refused twice") as err:
        _open(cur, new=True)
    assert err.value.retry
    assert _open(cur)["task"]["brief_md"] == TASK["brief_md"]  # the old one stays


def test_open_writes_a_task_from_the_module_and_resumes_it(
    cur: Context, model: Model
) -> None:
    model.replies.append(TASK)
    opened = _open(cur)
    assert opened["task"] == {
        "title": "Review the queue",
        "brief_md": TASK["brief_md"],
        "criteria": ["Names the simplest thing"],
        "starter": "",
    }
    assert (opened["status"], opened["code"], opened["files"], opened["passed"]) == (
        "open",
        "",
        [],
        0,
    )
    assert "SCENARIO" in model.prompts[0]
    assert "Good system design is boring." in model.prompts[0]
    assert _open(cur) == opened  # resumed: no second model call


def test_new_skips_the_open_task(cur: Context, model: Model) -> None:
    model.replies += [TASK, {**TASK, "title": "Second"}]
    first = _open(cur)["practice_id"]
    second = _open(cur, new=True)
    assert second["task"]["title"] == "Second"
    assert _stored(first)["status"] == "skipped"


def test_an_unfit_kind_stores_nothing(cur: Context, model: Model) -> None:
    model.replies += [
        {**TASK, "fits": False, "why": "No numbers here."},
        {**TASK, "brief_md": ""},
    ]
    assert _open(cur, "lab") == {"unfit": "No numbers here."}
    assert _open(cur, "lab") == {"unfit": "This kind of task does not fit the module."}
    assert store.every() == []


def test_a_lab_keeps_its_starter(cur: Context, model: Model) -> None:
    model.replies.append(TASK)
    opened = _open(cur, "lab")
    assert (opened["task"]["starter"], opened["code"]) == ("print(1)", "print(1)")


def test_own_code_asks_for_a_repo_first(cur: Context, model: Model, repo: Path) -> None:
    assert _open(cur, "own_code") == {
        "needs_repo": True,
        "repos": [{"name": "app", "last": "2026-11-30"}],
    }
    assert model.prompts == []


def test_own_code_attaches_the_files_the_reader_accepts(
    cur: Context, model: Model, repo: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(practice, "MAX_FILES_CHARS", 10)
    model.replies.append({**TASK, "files": ["app.py", ".env", "big.py"]})
    opened = _open(cur, "own_code", repo="app")
    assert (opened["repo"], opened["files"]) == ("app", ["app.py"])
    assert "Repo app" in model.prompts[0]


@pytest.mark.parametrize(
    ("body", "why"),
    [
        ({"module": "b"}, "no module 'b'"),
        ({"module": "zz"}, "no module 'zz'"),
        ({"repo": "app"}, "only an own_code task takes a repo"),
        ({"kind": "own_code", "repo": "nope"}, "no repo 'nope'"),
    ],
)
def test_open_refusals(
    cur: Context, model: Model, repo: Path, body: dict[str, Any], why: str
) -> None:
    with pytest.raises(RequestError, match=why):
        s.call(
            "practice_open",
            {"subject": SUBJ, "module": "a", "kind": "scenario", **body},
            cur,
        )


def test_a_subject_without_a_plan_is_refused(cur: Context, model: Model) -> None:
    with pytest.raises(RequestError, match="no module"):
        s.call(
            "practice_open", {"subject": "nothing", "module": "a", "kind": "lab"}, cur
        )


def test_a_turn_judges_and_a_pass_is_sticky(cur: Context, model: Model) -> None:
    model.replies += [TASK, {"reply_md": "Close.", "verdict": "not_yet"}]
    model.replies += [
        {"reply_md": "Yes.", "verdict": "pass"},
        {"reply_md": "Sure.", "verdict": "odd"},
    ]
    pid = _open(cur)["practice_id"]
    assert _turn(cur, pid)["verdict"] == "not_yet"
    passed = _turn(cur, pid, "Use a cron job")
    assert (
        passed["verdict"],
        passed["status"],
        passed["passed"],
        passed["attached"],
    ) == ("pass", "passed", 1, None)
    after = _turn(cur, pid, "Why?")
    assert (after["verdict"], after["status"]) == ("none", "passed")
    assert "kuhy: Keep it simple\ntutor: Close." in model.prompts[2]
    assert _stored(pid)["passed_ms"] == int(s.NOW * 1000)


def test_an_own_code_turn_attaches_a_file_or_a_commit(
    cur: Context, model: Model, repo: Path
) -> None:
    model.replies += [{**TASK, "files": []}, {"reply_md": "ok", "verdict": "none"}]
    model.replies.append({"reply_md": "ok", "verdict": "none"})
    pid = _open(cur, "own_code", repo="app")["practice_id"]
    got = _turn(cur, pid, attach={"repo": "app", "path": "app.py"})
    assert got["attached"] == {"repo": "app", "path": "app.py", "chars": 6}
    assert "x = 1" in model.prompts[1]
    sha = git(repo, "rev-parse", "--short", "HEAD")
    got = _turn(cur, pid, attach={"repo": "app", "commit": sha})
    assert got["attached"]["commit"] == sha
    assert _stored(pid)["thread"][-2]["md"].endswith(f"`app:{sha}`")


def test_turn_refusals(cur: Context, model: Model, repo: Path) -> None:
    model.replies += [TASK, {**TASK, "files": []}]
    scenario = _open(cur)["practice_id"]
    own = _open(cur, "own_code", repo="app")["practice_id"]
    with pytest.raises(RequestError, match="only an own_code task"):
        _turn(cur, scenario, attach={"repo": "app", "path": "app.py"})
    with pytest.raises(RequestError, match="not a readable"):
        _turn(cur, own, attach={"repo": "app", "path": ".env"})
    with pytest.raises(RequestError, match="unknown practice task"):
        _turn(cur, "0" * 12)


def test_a_lab_run_is_kept_and_reaches_the_next_turn(
    cur: Context, model: Model, monkeypatch: pytest.MonkeyPatch
) -> None:
    done = cr.ScriptResult(0, timed_out=False, stdout="loss 0.1\n", stderr="", ms=812.4)
    monkeypatch.setattr(cr, "run_script", lambda code: done)
    model.replies += [TASK, {"reply_md": "What does 0.1 mean?", "verdict": "none"}]
    pid = _open(cur, "lab")["practice_id"]
    run = s.call("practice_run", {"practice_id": pid, "code": "print(2)"}, cur)
    assert run == {
        "ok": True,
        "returncode": 0,
        "timed_out": False,
        "ms": 812,
        "stdout": "loss 0.1\n",
        "stderr": "",
    }
    assert _open(cur, "lab")["code"] == "print(2)"
    _turn(cur, pid, "It learned")
    assert "loss 0.1" in model.prompts[1]
    assert "His current code:\nprint(2)" in model.prompts[1]


def test_run_refusals(
    cur: Context, model: Model, monkeypatch: pytest.MonkeyPatch
) -> None:
    def broken(code: str) -> Any:
        msg = "no bwrap"
        raise cr.RunnerError(msg)

    monkeypatch.setattr(cr, "run_script", broken)
    model.replies += [TASK, TASK]
    scenario = _open(cur)["practice_id"]
    lab = _open(cur, "lab")["practice_id"]
    with pytest.raises(RequestError, match="only a lab"):
        s.call("practice_run", {"practice_id": scenario, "code": "x"}, cur)
    with pytest.raises(RequestError, match="no bwrap") as err:
        s.call("practice_run", {"practice_id": lab, "code": "x"}, cur)
    assert err.value.code == "worker_error"


def test_a_corrupt_task_file_is_skipped(cur: Context) -> None:
    store.folder().mkdir(parents=True)
    (store.folder() / "aaaaaaaaaaaa.json").write_text("[1]")
    (store.folder() / "bbbbbbbbbbbb.json").write_text("{")
    assert store.every() == []
    assert store.open_task(SUBJ, "a", "lab") is None


@pytest.mark.parametrize(
    ("kind", "body"),
    [
        ("practice_open", {"subject": SUBJ, "module": "a", "kind": "essay"}),
        (
            "practice_open",
            {"subject": SUBJ, "module": "a", "kind": "lab", "new": "yes"},
        ),
        (
            "practice_open",
            {"subject": SUBJ, "module": "a", "kind": "own_code", "repo": "../x"},
        ),
        ("practice_open", {"subject": "Bad Id", "module": "a", "kind": "lab"}),
        ("practice_turn", {"practice_id": "XYZ", "text": "hi"}),
        ("practice_turn", {"practice_id": "0" * 12, "text": "  "}),
        (
            "practice_turn",
            {"practice_id": "0" * 12, "text": "hi", "attach": {"repo": "a"}},
        ),
        (
            "practice_turn",
            {
                "practice_id": "0" * 12,
                "text": "hi",
                "attach": {"repo": "a", "path": "/etc/x"},
            },
        ),
        (
            "practice_turn",
            {
                "practice_id": "0" * 12,
                "text": "hi",
                "attach": {"repo": "a", "path": "a/../b"},
            },
        ),
        (
            "practice_turn",
            {
                "practice_id": "0" * 12,
                "text": "hi",
                "attach": {"repo": "a", "path": ""},
            },
        ),
        (
            "practice_turn",
            {
                "practice_id": "0" * 12,
                "text": "hi",
                "attach": {"repo": "a", "commit": "HEAD"},
            },
        ),
        ("practice_turn", {"practice_id": "0" * 12, "text": "hi", "attach": "app.py"}),
    ],
)
def test_bad_fields_are_refused(cur: Context, kind: str, body: dict[str, Any]) -> None:
    with pytest.raises(RequestError):
        s.call(kind, body, cur)


def test_material_reads_at_most_two_cached_sources(
    cur: Context, monkeypatch: pytest.MonkeyPatch
) -> None:
    from tutor.practice import material

    monkeypatch.setattr(material, "MAX_SOURCES", 1)
    other = "https://www.seangoedecke.com/taste/"
    sources.seed_text(other, "Taste is a set of values. " * 50)
    plan = cur.subjects.cards(SUBJ)
    plan["a2"] = card("a", 2, source=other)
    plan["a3"] = card("a", 3, source="https://uncached.example/x", excerpt="e")
    meta = cur.subjects.meta(SUBJ)
    assert meta is not None
    cur.subjects.commit(SUBJ, meta, practice_change(plan))
    found = material.gather(cur, SUBJ, "a")
    assert [u for u, _ in found.texts] == [URL]
    monkeypatch.setattr(material, "MAX_SOURCES", 3)
    assert [u for u, _ in material.gather(cur, SUBJ, "a").texts] == [URL, other]
    assert "(none cached)" in material.Material([], []).text()


def practice_change(cards: dict[str, Any]) -> Any:
    from tutor.curriculum.subject_store import Change

    return Change(cards=cards)
