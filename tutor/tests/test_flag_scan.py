# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Which flagged cards still wait for a fix (``flag_scan``)."""

from __future__ import annotations

from typing import TYPE_CHECKING, Any

from tutor.curriculum import flag_scan
from tutor.curriculum.ids import ulid
from tutor.curriculum.redraft import run
from tutor.tests._cur import T0, card, module, subject
from tutor.tests._redraft import car

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.curriculum.context import Context


def flag(ctx: Context, n: int, cid: str, rev: int = 1, subj: str = "car") -> str:
    """Append flag ``n`` on ``cid`` (at ``T0 + n`` s); returns its eid."""
    at = T0 + n * 1000
    eid = ulid(at, bytes([n % 256] * 10))
    event: dict[str, Any] = {"dev": "d1", "eid": eid, "k": "flag", "at": at}
    ctx.log.append([{**event, "s": subj, "c": cid, "rev": rev, "reason": f"r{n}"}])
    return eid


def test_open_flags_group_by_card_until_marked_tried(tmp_path: Path) -> None:
    ctx, _ = car(tmp_path)
    one, two, three = (
        flag(ctx, 1, "old-1"),
        flag(ctx, 2, "old-2"),
        flag(ctx, 3, "old-1"),
    )
    found = flag_scan.open_cards(ctx)
    assert [(f.card, f.module, f.eids, f.reasons) for f in found] == [
        ("old-1", "a", [one, three], ["r1", "r3"]),
        ("old-2", "a", [two], ["r2"]),
    ]
    flag_scan.mark(ctx, [one, three])
    assert flag_scan.of_card(ctx, "car", "old-1") is None
    assert flag_scan.of_card(ctx, "car", "old-2") is not None
    four = flag(ctx, 4, "old-1")  # a new flag on a tried card is open again
    again = flag_scan.of_card(ctx, "car", "old-1")
    assert again is not None
    assert again.eids == [four]


def test_a_redraft_run_of_the_module_counts_as_trying_older_flags(
    tmp_path: Path,
) -> None:
    ctx, fakes = car(tmp_path)
    flag(ctx, 5, "old-1")
    fakes.now[0] = T0 + 10_000
    run.start(ctx, only=frozenset({"car/a"}))
    assert flag_scan.open_cards(ctx) == []
    flag(ctx, 900, "old-2")
    assert [f.card for f in flag_scan.open_cards(ctx)] == ["old-2"]


def test_stale_suspended_archived_and_unknown_flags_are_not_open(
    tmp_path: Path,
) -> None:
    ctx, _ = car(tmp_path)
    flag(ctx, 1, "old-1", rev=2)  # another rev than the card's
    flag(ctx, 2, "gone")  # no such card
    flag(ctx, 3, "old-2", subj="bus")  # no such subject
    mods = [module("a", status="ready")]
    found = {"v": card("a", 1, suspended=True), "w": card("a", 2)}
    subject(ctx, "van", modules=mods, found=found)
    flag(ctx, 4, "v", subj="van")
    subject(ctx, "old", modules=mods, found={"o": card("a", 1)})
    archive = {"dev": "dev-pc", "eid": ulid(T0, bytes([99] * 10)), "at": T0}
    ctx.log.append([{**archive, "k": "subject_archive", "s": "old"}])
    flag(ctx, 6, "o", subj="old")
    assert flag_scan.open_cards(ctx) == []
