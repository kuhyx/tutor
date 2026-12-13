# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A start on a subject that waits for another goes there (``needs``).

kuhy, 2026-12-13: the subject's due reviews first, then the subject it
waits for, and only then back. A session opened before its module shut is
never continued on its untaught card.
"""

from __future__ import annotations

from typing import TYPE_CHECKING

from tutor.curriculum import archive, needs, phase_gate
from tutor.curriculum.errors import LOCKED, NO_CARD_LEFT, RequestError
from tutor.curriculum.source import SubjectSource
from tutor.store import Store
from tutor.tests._cur import T0, card, make_ctx, module, subject, taught
from tutor.tests._fakes import turn
from tutor.tests._relay_support import engine
from tutor.tests.test_relay_lanes import Rig, run

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.curriculum.context import Context


def _two(root: Path, *, lean_waits: bool = False) -> Context:
    """``car`` (module a waits for ``lean``) and ``lean`` (module l)."""
    ctx, _ = make_ctx(root)
    back = {"needs": ["car"], "waiting": ["car"]} if lean_waits else {}
    found = {f"l{i}": card("l", i) for i in range(2)}
    subject(ctx, "lean", modules=[module("l", status="ready", **back)], found=found)
    wait = {"needs": ["lean"], "waiting": ["lean"]}
    found = {f"c{i}": card("a", i) for i in range(2)} | {"z1": card("gone", 1)}
    mods = [module("a", status="ready", **wait), module("b", "a")]
    found |= {"b1": card("b", 1)}
    subject(ctx, modules=mods, found=found)
    return ctx


def _left(**extra: object) -> RequestError:
    return RequestError(NO_CARD_LEFT, "none", extra={"subject_id": "car", **extra})


def test_elsewhere_names_the_subject_waited_for(tmp_path: Path) -> None:
    ctx = _two(tmp_path)
    assert needs.elsewhere(ctx, _left()) == (
        "lean",
        "Cars waits for Cars first: this card is from it.",
    )
    for err in (
        RequestError(LOCKED, "x", extra={"subject_id": "car"}),
        RequestError(NO_CARD_LEFT, "x"),
        _left(gate_cards=["c0"]),
        _left(writing=True),
        RequestError(NO_CARD_LEFT, "x", extra={"subject_id": "lean"}),  # no wait
    ):
        assert needs.elsewhere(ctx, err) is None
    archive.subject_archive({"subject": "lean"}, ctx)
    assert needs.elsewhere(ctx, _left()) is None


def test_elsewhere_never_sends_to_itself_or_nowhere(tmp_path: Path) -> None:
    ctx, _ = make_ctx(tmp_path)
    for ref in ("car", "gone"):
        mods = [module("a", status="ready", needs=[ref], waiting=[ref])]
        subject(ctx, modules=mods)
        assert needs.elsewhere(ctx, _left()) is None


def test_a_shut_modules_untaught_card_is_refused(tmp_path: Path) -> None:
    ctx = _two(tmp_path)
    src = SubjectSource(Store(ctx.data_dir), ctx, "car")
    assert phase_gate.refuses(src, "c0")  # waits for lean
    assert phase_gate.refuses(src, "b1")  # locked: a not mastered
    assert not phase_gate.refuses(src, "nope")
    assert not phase_gate.refuses(src, "z1")  # its module is gone
    taught(ctx, "car", "c0", T0, 1)
    assert not phase_gate.refuses(src, "c0")  # taught: always revisitable
    lean = SubjectSource(Store(ctx.data_dir), ctx, "lean")
    assert not phase_gate.refuses(lean, "l0")


def test_a_start_goes_to_the_subject_waited_for(tmp_path: Path) -> None:
    eng, _ = engine(tmp_path, turn("Q1?"), turn("Q2?"))
    _two(tmp_path / "data")

    async def script(rig: Rig) -> None:
        got = await rig.send("session_start", {"subject": "car", "card": None})
        assert got["ok"], got
        assert (eng.source.subject, eng.card and eng.card.id) == ("lean", "l0")
        sid = eng.session_id
        log = (eng.store.root / "sessions" / f"{sid}.jsonl").read_text()
        assert "Cars waits for Cars first" in log
        body = {"subject": "car", "card": None, "resume": True}
        got = await rig.send("session_start", body)
        assert got["ok"], got
        assert eng.session_id == sid  # Continue: lean's open session

    run(eng, script)


def test_a_loop_of_waits_ends_in_no_card_left(tmp_path: Path) -> None:
    eng, _ = engine(tmp_path)
    _two(tmp_path / "data", lean_waits=True)

    async def script(rig: Rig) -> None:
        got = await rig.send("session_start", {"subject": "car", "card": None})
        assert (got["ok"], got["code"]) == (False, "no_card_left")

    run(eng, script)
