# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Signed rows between two PCs with a key each: nothing forged, nothing twice."""

from __future__ import annotations

import json
from typing import TYPE_CHECKING, Any

import earned_time
import pytest
from starlette.applications import Starlette
from starlette.testclient import TestClient

from tutor import signed_state
from tutor.__main__ import main as tutor_main
from tutor.curriculum import module_rows, review_due
from tutor.ledger_io import LedgerError, Paths, read_rows, write_rows

if TYPE_CHECKING:
    from pathlib import Path

LC = "leetcode-easy-algorithms-in-typescript"


def _sign(row: dict[str, Any], key: bytes) -> dict[str, Any]:
    return {**row, "hmac": str(earned_time.entry_signature(row, key))}


def _minute(n: int, day: str = "2026-12-24") -> dict[str, Any]:
    detail = {"minutes": 1, "ended_at": 1000.5 + n}
    return {"kind": "credit", "entry_id": f"m{n}", "day": day, "detail": detail}


def _due(module: str, at: float, *due: int) -> dict[str, Any]:
    detail = {"subject": LC, "module": module, "due_ms": list(due), "at": at}
    return {"kind": "review_due", "entry_id": f"due:{LC}:{module}:1", "detail": detail}


class Pc:
    """One PC: its key, its tutor files."""

    def __init__(self, root: Path, key: bytes) -> None:
        root.mkdir()
        self.key = key
        self.paths = Paths(data_dir=root, key_file=root / "key")
        self.paths.key_file.write_bytes(key)
        self.modules = root / "module_state.json"
        self.due = root / "review_due.json"
        self.held = root / "module_held.json"

    def done(self, module: str, at: float, *, done: bool = True) -> dict[str, Any]:
        return module_rows.signed_row([], (LC, module), done=done, at=at, key=self.key)

    def good(self, path: Path) -> list[object]:
        """The rows here that verify here, without their signatures."""
        rows = [r for r in read_rows(path) if isinstance(r, dict)]
        kept = [r for r in rows if earned_time.verified(r, self.key)]
        return [{k: v for k, v in r.items() if k != "hmac"} for r in kept]


@pytest.fixture
def main_pc(tmp_path: Path) -> Pc:
    pc = Pc(tmp_path / "main", b"main key")
    write_rows(pc.paths.ledger, [_sign(_minute(1, "2026-12-01"), pc.key)])
    write_rows(pc.modules, [pc.done("two-pointers", 50.0)])
    write_rows(pc.due, [_sign(_due("two-pointers", 60.0, 7, 9), pc.key)])
    pc.held.write_text('{"version": 1}', encoding="utf-8")
    return pc


@pytest.fixture
def laptop(tmp_path: Path) -> Pc:
    return Pc(tmp_path / "laptop", b"laptop key")


def test_an_empty_pc_gets_every_row_signed_with_its_own_key(
    main_pc: Pc, laptop: Pc
) -> None:
    state = json.loads(json.dumps(signed_state.export(main_pc.paths)))
    assert "hmac" not in json.dumps(state)
    assert signed_state.absorb(state, laptop.paths)
    assert laptop.good(laptop.paths.ledger) == [_minute(1, "2026-12-01")]
    assert laptop.good(laptop.modules) == main_pc.good(main_pc.modules)
    known = review_due.read_due(read_rows(laptop.due), laptop.key)
    assert known == {(LC, "two-pointers"): [7, 9]}
    assert laptop.held.read_text(encoding="utf-8") == '{\n "version": 1\n}'
    assert not signed_state.absorb(state, laptop.paths)  # nothing new, no write


def test_a_forged_row_is_never_sent(main_pc: Pc) -> None:
    rows = read_rows(main_pc.paths.ledger)
    forged = [{**_minute(9), "hmac": "0" * 64}, _minute(8), "text"]
    write_rows(main_pc.paths.ledger, [*rows, *forged])
    assert signed_state.export(main_pc.paths)["ledger"] == [_minute(1, "2026-12-01")]


def test_of_the_ledger_only_the_days_asked_for(main_pc: Pc) -> None:
    rows = read_rows(main_pc.paths.ledger)
    write_rows(main_pc.paths.ledger, [*rows, _sign(_minute(2), main_pc.key)])
    late = signed_state.export(main_pc.paths, since="2026-12-20")
    assert late["ledger"] == [_minute(2)]
    assert late["module_state"]


def test_a_copy_signed_by_the_other_pc_is_signed_in_its_place(
    main_pc: Pc, laptop: Pc
) -> None:
    """Kept as it was, the guard could not check the file: same time, not newer."""
    theirs = read_rows(main_pc.modules)
    stranger = {"kind": "module_state", "detail": "none"}
    write_rows(laptop.modules, [*theirs, *theirs, stranger, "text"])
    own = _sign(_minute(5), laptop.key)
    copy = read_rows(main_pc.paths.ledger)
    write_rows(laptop.paths.ledger, [*copy, own])
    signed_state.absorb(signed_state.export(main_pc.paths), laptop.paths)
    rows = read_rows(laptop.modules)
    assert laptop.good(laptop.modules) == main_pc.good(main_pc.modules)
    assert [r for r in rows if r in (stranger, "text")] == [stranger, "text"]
    assert len(rows) == 3  # one row of the module, and the two unknown ones
    ledger = laptop.good(laptop.paths.ledger)
    assert ledger == [_minute(1, "2026-12-01"), _minute(5)]


def test_the_later_state_of_a_module_counts(main_pc: Pc, laptop: Pc) -> None:
    write_rows(laptop.modules, [laptop.done("two-pointers", 70.0, done=False)])
    write_rows(laptop.due, [_sign(_due("two-pointers", 90.0, 1), laptop.key)])
    signed_state.absorb(signed_state.export(main_pc.paths), laptop.paths)
    states = module_rows.latest(read_rows(laptop.modules), laptop.key)
    assert states == {(LC, "two-pointers"): False}
    known = review_due.read_due(read_rows(laptop.due), laptop.key)
    assert known == {(LC, "two-pointers"): [1]}


def test_a_due_row_nobody_can_check_is_dropped(main_pc: Pc, laptop: Pc) -> None:
    odd = _sign({"kind": "review_due", "detail": "none"}, laptop.key)
    write_rows(laptop.due, [_sign(_due("stacks", 99.0, 3), b"no key of ours"), odd])
    signed_state.absorb(signed_state.export(main_pc.paths), laptop.paths)
    known = review_due.read_due(read_rows(laptop.due), laptop.key)
    assert known == {(LC, "two-pointers"): [7, 9]}


def test_no_held_file_leaves_the_one_here(main_pc: Pc, laptop: Pc) -> None:
    main_pc.held.unlink()
    laptop.held.write_text("{}", encoding="utf-8")
    signed_state.absorb(signed_state.export(main_pc.paths), laptop.paths)
    assert laptop.held.read_text(encoding="utf-8") == "{}"
    main_pc.held.write_text("{", encoding="utf-8")  # nor does a broken one
    assert signed_state.export(main_pc.paths)["held"] is None


@pytest.mark.parametrize("bad", [[], {"ledger": []}, {"ledger": ["text"]}])
def test_an_answer_of_another_shape_is_refused(laptop: Pc, bad: object) -> None:
    with pytest.raises(ValueError, match="not a signed state"):
        signed_state.absorb(bad, laptop.paths)
    assert not laptop.paths.ledger.exists()


def test_without_a_key_nothing_goes_out_or_in(main_pc: Pc, laptop: Pc) -> None:
    state = signed_state.export(main_pc.paths)
    main_pc.paths.key_file.unlink()
    laptop.paths.key_file.unlink()
    with pytest.raises(LedgerError, match="no signing key"):
        signed_state.export(main_pc.paths)
    with pytest.raises(LedgerError, match="no signing key"):
        signed_state.absorb(state, laptop.paths)


def _use(pc: Pc, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("TUTOR_DATA", str(pc.paths.data_dir))
    monkeypatch.setenv("TUTOR_KEY", str(pc.paths.key_file))


def test_the_route_answers_304_until_a_file_changes(
    main_pc: Pc, monkeypatch: pytest.MonkeyPatch
) -> None:
    _use(main_pc, monkeypatch)
    client = TestClient(Starlette(routes=[signed_state.route()]))
    first = client.get(signed_state.PATH)
    assert first.json() == signed_state.export(main_pc.paths)
    known = {"If-None-Match": first.headers["etag"]}
    assert client.get(signed_state.PATH, headers=known).status_code == 304
    later = client.get(signed_state.PATH, params={"since": "2027"}, headers=known)
    assert later.json()["ledger"] == []
    write_rows(main_pc.modules, [])
    assert client.get(signed_state.PATH, headers=known).json()["module_state"] == []
    main_pc.due.unlink()
    main_pc.paths.key_file.unlink()
    refused = client.get(signed_state.PATH, headers=known)
    assert (refused.status_code, refused.json()) == (503, {"error": "no signing key"})


def test_the_failover_carries_them_as_a_file(
    main_pc: Pc, laptop: Pc, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    blob = tmp_path / "signed.json"
    _use(main_pc, monkeypatch)
    assert tutor_main(["signed-state", "export", str(blob)]) == 0
    assert blob.stat().st_mode & 0o777 == 0o600
    _use(laptop, monkeypatch)
    assert tutor_main(["signed-state", "absorb", str(blob)]) == 0
    assert laptop.good(laptop.modules) == main_pc.good(main_pc.modules)
    blob.write_text("{", encoding="utf-8")
    assert tutor_main(["signed-state", "absorb", str(blob)]) == 1
