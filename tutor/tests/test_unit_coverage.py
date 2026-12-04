# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Post-mortem prefix-sums, drafting: a gated module is drafted against its problems.

``unit_problems`` reads the guard's files, ``coverage`` drafts with the coverage
rules (one top-up for uncovered problems, orphans dropped) and stores the
report; ``vet`` refuses a bare "What is X?" front on a gated subject.
"""

from __future__ import annotations

import json
from typing import TYPE_CHECKING, Any

import pytest

from tutor.curriculum import cardgen, coverage, judge, unit_problems, vet, wiki
from tutor.tests._cur import make_ctx, module, subject

if TYPE_CHECKING:
    from pathlib import Path

LC = "leetcode-easy-algorithms-in-typescript"
CURRICULUM = {
    "claim_order": ["scans", "prefix-sums"],
    "units": [
        {
            "id": "scans",
            "tags": ["array"],
            "tutor": {"subject": LC, "modules": ["scans"]},
        },
        {
            "id": "prefix-sums",
            "tags": ["prefix-sum"],
            "tutor": {"subject": LC, "modules": ["a"]},
        },
    ],
}


def _p(slug: str, tags: list[str], ac: float, diff: str = "Easy") -> dict[str, Any]:
    return {
        "titleSlug": slug,
        "title": slug.title(),
        "difficulty": diff,
        "acRate": ac,
        "paidOnly": False,
        "topicTags": [{"slug": t} for t in tags],
    }


@pytest.fixture
def guard(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    cur, pool = tmp_path / "curriculum.json", tmp_path / "pool.json"
    cur.write_text(json.dumps(CURRICULUM))
    problems = [
        _p("running-sum", ["array", "prefix-sum"], 80),  # latest claim: prefix-sums
        _p("pivot-index", ["array", "prefix-sum"], 60),
        _p("two-sum", ["array"], 90),  # scans only
        _p("hard-one", ["prefix-sum"], 99, "Hard"),
    ]
    pool.write_text(json.dumps({"problems": problems}))
    monkeypatch.setenv("TUTOR_GUARD_CURRICULUM", str(cur))
    monkeypatch.setenv("TUTOR_GUARD_POOL", str(pool))
    return tmp_path


def test_a_modules_problems_are_its_latest_claimed_easy_ones(guard: Path) -> None:
    got = unit_problems.problems(LC, "a")
    assert [p["slug"] for p in got] == ["running-sum", "pivot-index"]
    assert got[0]["tags"] == ["array", "prefix-sum"]
    assert unit_problems.problems(LC, "nope") == []


def test_a_missing_guard_file_gives_no_problems(
    guard: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("TUTOR_GUARD_CURRICULUM", str(guard / "missing.json"))
    assert unit_problems.problems(LC, "a") == []


def _card(cid: str, front: str) -> dict[str, Any]:
    return {
        "id": cid,
        "front": front,
        "back": "total - leftSum - nums[i], because the sides and i make the total.",
        "source": 1,
        "excerpt": "part 1 turns the crank shaft round and round",
        "requires": [],
    }


def test_drafting_tops_up_uncovered_problems_and_drops_orphans(
    guard: Path, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    ctx, fakes = make_ctx(tmp_path / "data")
    source = wiki.Source("https://en.wikipedia.org/wiki/A", "A", "text a")
    monkeypatch.setattr(cardgen, "sources", lambda *_: [source])
    monkeypatch.setattr(judge, "gate", lambda _c, _s, cards, _t, _k: (cards, []))
    subject(ctx, LC, modules=[module("a", status="generating")], found={})
    first = [
        _card(f"c{i}", f"At index {i} you know total and leftSum. Right?")
        for i in range(5)
    ]
    first.append(_card("lonely", "Which loop prints every prefix of nums?"))
    fam = {
        "name": "split",
        "slugs": ["running-sum"],
        "cards": [f"c{i}" for i in range(5)],
    }
    fakes.replies.append(
        {"cards": first, "families": [fam], "uncovered": ["pivot-index"], "twins": []}
    )
    top = {"name": "pivot", "slugs": ["pivot-index"], "cards": ["p0"]}
    fakes.replies.append(
        {
            "cards": [_card("p0", "Where does pivot index i leave the left sum?")],
            "families": [top],
            "uncovered": [],
            "twins": [{"keep": "running-sum", "hold": "pivot-index"}],
        }
    )
    assert cardgen.generate(ctx, LC, "a")["status"] == "ready"
    rep = json.loads(coverage.path(tmp_path / "data", LC).read_text())["a"]
    assert rep["problems"] == ["running-sum", "pivot-index"]
    assert rep["topped_up"] is True
    assert rep["uncovered"] == []
    assert rep["orphans_dropped"] == ["lonely"]
    assert rep["drafted"] == 6
    assert "lonely" not in ctx.subjects.cards(LC)
    lines = coverage.lines(tmp_path / "data", LC, "a")
    assert lines[1] == "  family split: running-sum -> c0, c1, c2, c3, c4"
    assert "  uncovered: (none)" in lines


def test_a_bare_definition_front_is_refused_on_a_gated_subject() -> None:
    assert vet.definition_front("What is an exclusive scan?")
    assert vet.definition_front("What does LIFO stand for?")
    assert not vet.definition_front(
        "What does st.pop() return in TypeScript when the stack st is empty?"
    )
    assert not vet.definition_front(
        "At index i you know total and leftSum. What is rightSum?"
    )
