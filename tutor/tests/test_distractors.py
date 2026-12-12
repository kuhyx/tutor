# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The drill's wrong options (``distractors``)."""

from __future__ import annotations

from tutor import drill_fit
from tutor.cards import Card, Topic
from tutor.distractors import OPTIONS, fits, options_for


def _card(cid: str, back: str, topic: str = "t", front: str = "front?") -> Card:
    return Card(cid, front, back, "https://x.org", "x", Topic(topic, topic, ("",)))


def test_closest_backs_win_over_topic() -> None:
    target = _card("c0", "a 4-byte floating point number", front="REAL type size?")
    pool = [
        target,
        _card("c1", "the watchdog aborts the task"),
        _card("c2", "INT is a 2-byte integer", "u", front="INT type size?"),
        _card("c3", "DINT is a 4-byte integer", "u", front="DINT type size?"),
        _card("c4", "LREAL: an 8-byte floating point number", "u"),
        _card("c5", "the rack holds modules"),
    ]
    shown, answer = options_for(target, pool, "seed")
    assert shown[answer] == target.back
    assert len(shown) == OPTIONS
    assert "the watchdog aborts the task" not in shown
    assert "the rack holds modules" not in shown


def test_ties_prefer_the_topic_and_skip_duplicates() -> None:
    target = _card("c0", "x", front="?")  # no content words: every score ties
    pool = [
        target,
        _card("c1", "near1", front="?"),
        _card("c2", "near2", front="?"),
        _card("c3", "x", front="?"),  # same text as the answer: never an option
        _card("c4", "near1", front="?"),  # duplicate text: once
        _card("c5", "far1", "u", front="?"),
        _card("c6", "far2", "u", front="?"),
    ]
    shown, answer = options_for(target, pool, "seed")
    assert shown[answer] == "x"
    assert {"near1", "near2"} <= set(shown)
    assert len(set(shown)) == len(shown) == OPTIONS
    assert options_for(target, pool, "seed") == (shown, answer)


def test_a_lone_card_and_wordless_cards() -> None:
    target = _card("c0", "ok", front="?")
    assert options_for(target, [target], "seed") == (["ok"], 0)
    shown, _ = options_for(target, [target, _card("c1", "no", front="!")], "s")
    assert sorted(shown) == ["no", "ok"]


def test_a_long_back_gives_way_to_the_next_closest() -> None:
    # Two 5-line backs fill most of the phone's drill page: a third closest
    # one would overflow it, so the short far one takes the last place.
    words = ["alpha", "bravo", "charlie", "delta", "echo"]
    target = _card("c0", "delta echo", front="alpha bravo charlie?")
    pool = [
        target,
        *(_card(f"c{i}", "\n".join(words) + f" {i}") for i in range(1, 4)),
        _card("c9", "short", "u", front="?"),
    ]
    shown, answer = options_for(target, pool, "seed")
    assert shown[answer] == "delta echo"
    assert len(shown) == OPTIONS
    assert "short" in shown
    assert sum(o.startswith("alpha") for o in shown) == 2
    assert fits(target, shown)
    wrong = [o for o in shown if o != target.back]
    assert drill_fit.question_height(target.front, target.back, wrong) == 415
    assert drill_fit.question_height(target.front, target.back, [*wrong, wrong[0]]) > (
        drill_fit.QUESTION_BUDGET
    )


def test_fits_needs_a_wrong_option() -> None:
    target = _card("c0", "ok", front="?")
    assert not fits(target, ["ok"])
    assert fits(target, ["ok", "no"])
