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
from tutor.tests._cur import card, make_ctx, module, subject, taught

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


def _earlier(ctx: Any) -> dict[str, Any]:
    """Module a's earlier untaught, taught, post-mortem and named cards."""
    pm = "https://postmortem.leetcode-coach.invalid/prefix-sums-future/1/x"
    return {
        "old-1": card("a", 1),
        "old-2": card("a", 2),
        "old-taught": card("a", 3),
        "old-named": card("a", 4),
        "pm-card": card("a", 5, source=pm),
    }


def test_a_gated_draft_suspends_earlier_cards_no_family_names(
    guard: Path, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    ctx, fakes = make_ctx(tmp_path / "data")
    source = wiki.Source("https://en.wikipedia.org/wiki/A", "A", "text a")
    monkeypatch.setattr(cardgen, "sources", lambda *_: [source])
    monkeypatch.setattr(judge, "gate", lambda _c, _s, cards, _t, _k: (cards, []))
    found = _earlier(ctx)
    subject(ctx, LC, modules=[module("a", status="generating")], found=found)
    taught(ctx, LC, "old-taught", 1_800_000_000)
    new = [
        _card(f"n{i}", f"At index {i} you know total and leftSum.") for i in range(4)
    ]
    fam = {
        "name": "split",
        "slugs": ["running-sum", "pivot-index"],
        "cards": ["n0", "n1", "n2", "n3", "old-named"],
    }
    fakes.replies.append(
        {"cards": new, "families": [fam], "uncovered": [], "twins": []}
    )
    out = cardgen.generate(ctx, LC, "a")
    cards = ctx.subjects.cards(LC)
    assert sorted(c for c, r in cards.items() if r.suspended) == ["old-1", "old-2"]
    assert out["cards"] == 7  # 4 new, named, taught, post-mortem
    rep = coverage.report(tmp_path / "data", LC, "a")
    assert rep["stale_suspended"] == ["old-1", "old-2"]
    lines = coverage.lines(tmp_path / "data", LC, "a")
    assert "  earlier cards suspended (no problem): old-1, old-2" in lines


def test_prune_suspends_a_drafted_modules_stale_cards_once(
    guard: Path, tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    ctx, _ = make_ctx(tmp_path / "data")
    found = {**_earlier(ctx), "named-2": card("a", 6)}
    subject(ctx, LC, modules=[module("a", status="ready")], found=found)
    taught(ctx, LC, "old-taught", 1_800_000_000)
    rep = {"problems": ["p"], "families": [{"cards": ["old-named", "named-2"]}]}
    coverage.save(tmp_path / "data", LC, "a", rep, ["old-named"])
    assert coverage.prune(ctx, LC, "a") == ["old-1", "old-2"]
    assert ctx.subjects.plan(LC).module("a").cards == 4
    assert coverage.prune(ctx, LC, "a") == []
    assert coverage.report(tmp_path / "data", LC, "a")["stale_suspended"] == [
        "old-1",
        "old-2",
    ]


def test_stale_keeps_everything_without_problems_or_below_the_minimum() -> None:
    cards = {f"x{i}": card("a", i) for i in range(6)}
    assert coverage.stale(cards, "a", {"problems": []}, set()) == []
    rep = {"problems": ["p"], "families": [{"cards": ["x0"]}]}
    assert coverage.stale(cards, "a", rep, set()) == []  # 1 left < MIN_KEPT
    assert coverage.stale(cards, "a", rep, {"x1", "x2", "x3"}) == ["x4", "x5"]


def test_a_bare_definition_front_is_refused_on_a_gated_subject() -> None:
    assert vet.definition_front("What is an exclusive scan?")
    assert vet.definition_front("What does LIFO stand for?")
    assert not vet.definition_front(
        "What does st.pop() return in TypeScript when the stack st is empty?"
    )
    assert not vet.definition_front(
        "At index i you know total and leftSum. What is rightSum?"
    )
