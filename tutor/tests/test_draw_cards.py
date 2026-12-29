# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``python -m tutor draw-cards``: order, retry, storing, refusals, re-run."""

from __future__ import annotations

import fcntl
import json
import re
import shutil
from typing import TYPE_CHECKING, Any

from tutor import __main__ as tutor_main, card_visual
from tutor.curriculum import archive, card_ops, draw_cards, draw_ledger, draw_prompt
from tutor.curriculum.errors import CLAUDE_UNAVAILABLE, MODEL_ERROR, RequestError
from tutor.curriculum.subject_store import Change
from tutor.tests._cur import T0, card, make_ctx, module, subject, taught

if TYPE_CHECKING:
    from pathlib import Path

    import pytest

    from tutor.curriculum.context import Context
    from tutor.tests._cur import Fakes

FIGURE = {
    "title": "a line",
    "x": [0, 1],
    "y": [0, 1],
    "axes": True,
    "items": [{"kind": "plot", "expr": "x"}],
}
RED = "void main() { gl_FragColor = vec4(1.0, 0.0, 0.0, 1.0); }"


def _nowait(_ctx: Context) -> None:
    """Tests have no live chat to wait for."""


def _drawn(cid: str, **over: Any) -> dict[str, Any]:
    return {"id": cid, "side": "back", "figure": FIGURE, "shader": None, **over}


def _shaded(cid: str, source: str) -> dict[str, Any]:
    return _drawn(cid, figure=None, shader={"title": "red", "source": source})


def _cars(tmp_path: Path, name: str = "car", n: int = 3, **kw: Any) -> Any:
    ctx, fakes = make_ctx(tmp_path)
    subject(
        ctx,
        name,
        modules=[module("a", status="ready", cards=n), module("b", "a")],
        found={f"{name}-{i}": card("a", i) for i in range(1, n + 1)},
        **kw,
    )
    return ctx, fakes


def _run(ctx: Context, *argv: str) -> int:
    return draw_cards.main(list(argv), lambda _dir: ctx, _nowait)


def _visuals(ctx: Context, name: str = "car") -> dict[str, dict[str, Any]]:
    return {cid: rec.visual for cid, rec in ctx.subjects.cards(name).items()}


def _asked(fakes: Fakes) -> list[list[str]]:
    """The card ids of each call."""
    return [
        re.findall(r'^\{"id": "([^"]+)"', p, re.MULTILINE) for _, p in fakes.prompts
    ]


def test_every_live_card_gets_one_and_keeps_its_rev(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    ctx, fakes = _cars(tmp_path)
    cards = ctx.subjects.cards("car")
    cards["car-3"].suspended = True
    ctx.subjects.commit("car", ctx.subjects.need_meta("car"), Change(cards=cards))
    rev = ctx.subjects.need_meta("car").rev
    fakes.replies = [{"cards": [_drawn("car-1"), _shaded("car-2", RED), "junk"]}]

    assert _run(ctx) == 0

    got = ctx.subjects.cards("car")
    assert got["car-1"].visual["figure"]["title"] == "a line"
    assert got["car-2"].visual["shader"]["source"] == RED
    assert got["car-3"].visual == {}
    assert [r.rev for r in got.values()] == [r.rev for r in cards.values()]
    assert ctx.subjects.need_meta("car").rev == rev + 1
    system, prompt = fakes.prompts[0]
    assert "`figure` is a graph" in system
    assert "GLSL ES 1.00" in system
    assert "Subject: Cars. Topics: A." in prompt
    out = capsys.readouterr().out
    assert "car: 2 drawn, 0 not" in out
    saved = next((tmp_path / "backups").glob("draw-cards-*")) / "car" / "cards.json"
    assert '"visual"' not in saved.read_text()

    assert _run(ctx) == 0  # nothing left: no call
    assert len(fakes.prompts) == 1


def test_untaught_cards_first_then_taught_then_archived(tmp_path: Path) -> None:
    ctx, fakes = _cars(tmp_path, "old", 1)
    _cars(tmp_path, "automation", 2)
    _cars(tmp_path, "car", 2)
    archive.subject_archive({"subject": "old"}, ctx)
    taught(ctx, "car", "car-1", T0)
    (tmp_path / "progress.json").write_text(
        json.dumps({"cards_done": {"automation-1": {"at": "x", "session": "s"}}})
    )
    todo = draw_cards.batches(ctx, None)
    assert [b.ids for b in todo] == [
        ("automation-2",),
        ("car-2",),
        ("automation-1",),
        ("car-1",),
        ("old-1",),
    ]
    assert fakes.prompts == []


def test_a_refused_drawing_goes_back_once_with_the_reason(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    ctx, fakes = _cars(tmp_path)
    bad = {**FIGURE, "items": [{"kind": "plot", "expr": "foo(x)"}]}
    loop = "void main() { while (true) {} }"
    fakes.replies = [
        {"cards": [_drawn("car-1", figure=bad), _shaded("car-2", loop)]},
        {
            "cards": [
                _drawn("car-1"),
                _drawn("car-1", figure=None),  # a second, worse one: the first stays
                _drawn("car-2", figure=None),
                _drawn("other"),
            ]
        },
    ]
    assert _run(ctx) == 1
    assert [cid for cid, v in _visuals(ctx).items() if v] == ["car-1"]
    again = fakes.prompts[1][1]
    assert "were refused" in again
    assert "foo" in again
    assert "car-2: the shader does not run: loops must be `for`" in again
    assert "car-3: it was missing from your answer" in again
    out = capsys.readouterr().out
    assert "car: 1 drawn, 2 not" in out
    assert "2 without a drawing" in out


def test_an_undrawable_answer_has_a_reason() -> None:
    assert draw_cards.judged({}) == ({}, ["no drawing"])


def test_glsl_is_compiled_where_there_is_a_compiler(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    if shutil.which(draw_cards.GLSLANG):  # not on every machine
        own = "precision mediump float;\nuniform vec2 u_resolution;\n" + RED
        assert draw_cards.compile_error(own) == ""
        st = "void main() { gl_FragColor = vec4(gl_FragCoord.xy / u_resolution, "
        assert draw_cards.compile_error(st + "fract(u_time), 1.0); }") == ""
        assert draw_cards.compile_error(st + "u_mouse.x / 256.0, 1.0); }") == ""
        assert "nope" in draw_cards.compile_error("void main() { nope = 1.0; }")
    monkeypatch.setattr(draw_cards, "GLSLANG", "no-such-compiler")
    assert draw_cards.compile_error("void main() { nope = 1.0; }") == ""


def test_the_scene_in_the_prompt_is_itself_a_good_drawing() -> None:
    assert draw_prompt.SCENE in draw_prompt.SYSTEM
    coded = {"title": "Left: ray traced.", "source": draw_prompt.SCENE.strip()}
    raw = {"side": "back", "figure": None, "shader": coded}
    assert draw_cards.judged(raw) == ({"side": "back", "shader": coded}, [])
    assert card_visual.size(raw) < card_visual.MAX_BYTES["shader"] / 2


def test_the_compilers_words_reach_the_model(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    fake = tmp_path / "glsl"
    fake.write_text("#!/bin/sh\necho stdin\necho 'ERROR: 0:3: bad'\nexit 2\n")
    fake.chmod(0o755)
    monkeypatch.setattr(draw_cards, "GLSLANG", str(fake))
    assert draw_cards.compile_error(RED) == "ERROR: 0:3: bad"
    assert draw_cards.judged(_shaded("car-1", RED)) == (
        {},
        ["the shader does not run: ERROR: 0:3: bad"],
    )


def test_a_card_that_changed_meanwhile_is_left_alone(tmp_path: Path) -> None:
    ctx, fakes = _cars(tmp_path)
    fakes.replies = [{"cards": [_drawn(f"car-{i}") for i in (1, 2, 3)]}]

    def meanwhile(ctx: Context) -> None:
        cards = ctx.subjects.cards("car")
        cards["car-1"].rev += 1
        del cards["car-2"]
        ctx.subjects.commit("car", ctx.subjects.need_meta("car"), Change(cards=cards))

    assert draw_cards.main([], lambda _dir: ctx, meanwhile) == 1
    assert [cid for cid, v in _visuals(ctx).items() if v] == ["car-3"]


def test_nothing_is_written_when_every_card_changed(tmp_path: Path) -> None:
    ctx, fakes = _cars(tmp_path, n=1)
    fakes.replies = [{"cards": [_drawn("car-1")]}]

    def meanwhile(ctx: Context) -> None:
        cards = ctx.subjects.cards("car")
        cards["car-1"].rev += 1
        ctx.subjects.commit("car", ctx.subjects.need_meta("car"), Change(cards=cards))

    batch = draw_cards.batches(ctx, "car")[0]
    drawn, bad = draw_cards.draw_batch(ctx, batch, meanwhile)
    assert (drawn, bad) == ([], {"car-1": "the card changed meanwhile"})


def test_redo_draws_the_named_cards_again(tmp_path: Path) -> None:
    ctx, fakes = _cars(tmp_path)
    fakes.replies = [{"cards": [_drawn(f"car-{i}") for i in (1, 2, 3)]}]
    assert _run(ctx) == 0
    new = {**FIGURE, "title": "better"}
    fakes.replies = [{"cards": [_drawn("car-2", figure=new)]}]
    assert _run(ctx, "--redo", "--ids", "car-2") == 0
    titles = [v["figure"]["title"] for v in _visuals(ctx).values()]
    assert titles == ["a line", "better", "a line"]


def test_the_timer_asks_for_a_card_once(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    ctx, fakes = _cars(tmp_path)
    fakes.replies = [
        {"cards": [_drawn("car-1")]},
        {"cards": []},  # car-2 and car-3 are refused twice
    ]
    assert _run(ctx, "--new") == 0
    assert draw_ledger.asked(ctx) == {"car/car-1", "car/car-2", "car/car-3"}

    # A drawing the learner took off stays off; no call, no backup.
    card_ops.draw(ctx, "car", {"car-1": {}})
    backups = len(list((tmp_path / "backups").iterdir()))
    assert _run(ctx, "--new") == 0
    assert "no card to draw" in capsys.readouterr().out
    assert len(fakes.prompts) == 2
    assert len(list((tmp_path / "backups").iterdir())) == backups

    # A new card is drawn; a run by hand takes the old ones too.
    cards = ctx.subjects.cards("car") | {"car-4": card("a", 4)}
    ctx.subjects.commit("car", ctx.subjects.need_meta("car"), Change(cards=cards))
    fakes.replies = [{"cards": [_drawn("car-4")]}]
    assert _run(ctx, "--new") == 0
    assert _asked(fakes)[-1] == ["car-4"]
    fakes.replies = [{"cards": [_drawn(f"car-{i}") for i in (1, 2, 3)]}]
    assert _run(ctx) == 0
    assert all(_visuals(ctx).values())


def test_the_ledger_holds_the_drawings_of_the_chat_not_a_changed_card(
    tmp_path: Path,
) -> None:
    ctx, fakes = _cars(tmp_path, n=2)
    card_ops.draw(ctx, "car", {"car-1": draw_cards.judged(_drawn("car-1"))[0]})
    fakes.replies = [{"cards": [_drawn("car-2")]}]

    def meanwhile(ctx: Context) -> None:
        cards = ctx.subjects.cards("car")
        cards["car-2"].rev += 1
        ctx.subjects.commit("car", ctx.subjects.need_meta("car"), Change(cards=cards))

    assert draw_cards.main(["--new"], lambda _dir: ctx, meanwhile) == 0
    assert draw_ledger.asked(ctx) == {"car/car-1"}  # car-2 is asked again next time


def test_a_dry_run_and_a_limit(
    tmp_path: Path, capsys: pytest.CaptureFixture[str], monkeypatch: pytest.MonkeyPatch
) -> None:
    ctx, fakes = _cars(tmp_path)
    assert _run(ctx, "--dry-run", "--limit", "2") == 0
    assert "car: car-1, car-2\n" in capsys.readouterr().out
    assert not (tmp_path / "backups").exists()
    monkeypatch.setattr(draw_cards, "BATCH", 1)
    fakes.replies = [{"cards": [_drawn("car-1")]}, {"cards": [_drawn("car-2")]}]
    assert _run(ctx, "--limit", "2", "--jobs", "1") == 1  # car-3 is left
    assert _asked(fakes) == [["car-1"], ["car-2"]]


def test_a_failed_call_costs_its_batch_an_outage_the_run(
    tmp_path: Path, capsys: pytest.CaptureFixture[str], monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(draw_cards, "BATCH", 1)
    ctx, fakes = _cars(tmp_path)
    fakes.replies = [
        RequestError(MODEL_ERROR, "gibberish"),
        {"cards": [_drawn("car-2")]},
        RequestError(CLAUDE_UNAVAILABLE, "limit reached"),
    ]
    assert _run(ctx, "--jobs", "1") == 2
    said = capsys.readouterr()
    assert "car: failed: car-1: gibberish" in said.out
    assert "stopped: limit reached" in said.err
    assert [cid for cid, v in _visuals(ctx).items() if v] == ["car-2"]


def test_an_unknown_subject_and_a_second_run_are_refused(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    ctx, fakes = _cars(tmp_path)
    assert _run(ctx, "--subject", "boat") == 2
    assert "unknown subject 'boat'" in capsys.readouterr().err
    with (tmp_path / draw_cards.LOCK_FILE).open("w") as held:
        fcntl.flock(held, fcntl.LOCK_EX)
        assert _run(ctx, "--subject", "car") == 2
    assert "another draw-cards run" in capsys.readouterr().err
    assert fakes.prompts == []


def test_it_is_a_tool_of_the_package() -> None:
    assert tutor_main.TOOLS["draw-cards"] is draw_cards
