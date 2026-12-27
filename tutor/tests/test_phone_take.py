# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Sessions taught on the phone: each line taken in once, each minute paid once.

The ledger mints gaming time, so every case ends in :func:`paid`, the minutes
the real writer put into a (temporary) ledger, against the time studied.
Quotas as in ``test_carry`` (Sat 10-24 / Sun 10-25: 50 minutes).
"""

from __future__ import annotations

import json
import time
from pathlib import Path
import random
from typing import TYPE_CHECKING, Any

import pytest

from tutor import leftover, phone_index, phone_take, resume
from tutor.clock import EngagementClock, joined
from tutor.ledger_io import default_paths
from tutor.tests._fakes import FakeSession
from tutor.tests.test_carry import at, rows
from tutor.tests.test_engine import make

if TYPE_CHECKING:
    from tutor.engine import Engine

DEV = "0b6f2c1e-8f2a-4c1d-9e3b-7a5d4c3b2a10"
ANSWER = "the coil pulls the contact closed"
TURN = {"message": "Next?", "low_effort": False, "check": None}
Lines = list[dict[str, Any]]


def sid_at(t: float, tag: str) -> str:
    """The session id of a session started at ``t``."""
    minute = int((t - at(24, 0)) // 60)
    return (
        f"202610{24 + minute // 1440}-{minute // 60 % 24:02d}{minute % 60:02d}00-{tag}"
    )


def talk(t0: float, *gaps: float, end: str = "", carry_in: float = 0.0) -> Lines:
    """A session from ``t0``: each reply comes ``gap`` s after the tutor's message.

    Its monotonic clock runs with the wall clock, as an untouched phone's does.
    """
    out: Lines = [
        {"type": "start", "card": "c1", "t": t0, "carry_in": carry_in},
        {"type": "tutor", "t": t0, "turn": TURN},
    ]
    t = t0
    for i, gap in enumerate(gaps):
        t += gap
        out.append({"type": "learner", "t": t, "text": ANSWER, "msg_id": str(i)})
        out.append({"type": "tutor", "t": t, "turn": TURN})
    if end:
        out.append({"type": end, "t": t})
    return [e | {"mono": e["t"], "boot": "b1"} for e in out]


class World:
    """The PC's disk and ledger, and the phone's lines in the database."""

    def __init__(self, tmp_path: Path) -> None:
        self.engine: Engine = make(tmp_path, FakeSession())
        self.folder = self.engine.store.root / "sessions"
        self.folder.mkdir(parents=True, exist_ok=True)

    def pc(self, t0: float, *gaps: float, tag: str = "aaaa", end: str = "") -> str:
        """The PC teaches a card, seeded as the engine does it."""
        sid = sid_at(t0, tag)
        seed = leftover.seed(self.folder, sid[:8])
        self.add(sid, talk(t0, *gaps, end=end, carry_in=seed))
        return sid

    def add(self, sid: str, events: Lines) -> None:
        with (self.folder / f"{sid}.jsonl").open("a") as handle:
            handle.writelines(json.dumps(e) + "\n" for e in events)
        self.engine.pay_phone(sid)  # the engine pays its own turns the same way

    def sync(self, sid: str, lines: Lines, now: float) -> int:
        """One round of the take-in with the first ``lines`` of ``sid`` uploaded."""
        have = phone_take.take(self.folder, sid, DEV, dict(enumerate(lines, 1)), now)
        self.settle(now, sid)
        return have

    def settle(self, now: float, *more: str) -> None:
        due = [s for s, e in phone_index.read(self.folder).items() if e["due"]]
        for sid in sorted({*due, *more}):
            phone_take.settle(self.folder, sid, DEV, now, self.engine.pay_phone)
        leftover.pay(self.folder, now=now)

    def text(self, sid: str) -> str:
        return (self.folder / f"{sid}.jsonl").read_text()


def paid() -> int:
    """All minutes the ledger pays."""
    if not default_paths().ledger.is_file():
        return 0
    return sum(int(r["detail"]["minutes"]) for r in rows())


@pytest.fixture
def world(tmp_path: Path) -> World:
    return World(tmp_path)


def test_a_phone_session_is_paid_once_however_often_it_comes(world: World) -> None:
    t0 = at(24, 10)
    sid, lines = sid_at(t0, "bbbb"), talk(t0, 90, 100, 110, end="stop")
    assert world.sync(sid, lines, t0 + 4000) == len(lines)
    before = world.text(sid)
    assert paid() == 5
    for _ in range(3):
        assert world.sync(sid, lines, t0 + 5000) == len(lines)
    assert world.text(sid) == before
    assert paid() == 5
    assert not phone_index.read(world.folder)[sid]["due"]


def test_parts_of_a_session_pay_what_the_whole_does(world: World) -> None:
    t0 = at(24, 10)
    sid, lines = sid_at(t0, "bbbb"), talk(t0, 90, 100, 110, end="stop")
    for n in range(len(lines) + 1):
        world.sync(sid, lines[:n], t0 + 4000)
        assert paid() <= 5
    assert paid() == 5


def test_a_later_day_pays_the_rest_of_an_old_session(world: World) -> None:
    t0 = at(24, 10)
    world.pc(at(24, 9), 45, end="stop")
    sid, lines = sid_at(t0, "bbbb"), talk(t0, 45, 45, 45)
    world.sync(sid, lines[:4], t0 + 60)
    world.settle(at(25, 9))  # the day is over, the session is not
    assert paid() == 0
    world.sync(sid, lines, at(25, 10))
    newer = at(25, 9, 30)
    world.sync(sid_at(newer, "cccc"), talk(newer, 10), at(25, 10))
    assert paid() == 3  # 45 s on the PC and 135 s on the phone


def test_a_live_pc_card_and_the_phone_share_no_part_minute(world: World) -> None:
    world.pc(at(24, 10), 30, end="stop")
    live = world.pc(at(24, 11), 0)  # opens with the 30 s
    t0 = at(24, 10, 20)
    world.sync(sid_at(t0, "bbbb"), talk(t0, 30, end="stop"), at(24, 11, 1))
    assert paid() == 0  # the live card may still use the first 30 s
    world.add(live, talk(at(24, 11, 2), 30)[1:])
    assert paid() == 1
    world.settle(at(25, 9))
    assert paid() == 1  # 90 s


@pytest.mark.parametrize("reply", [540.0, None])
def test_an_open_answer_window_holds_the_minutes_inside_it(
    world: World, reply: float | None
) -> None:
    t0 = at(24, 10)
    live = world.pc(t0)  # the tutor asks, then the PC is out of reach
    sid, lines = sid_at(t0 + 60, "bbbb"), talk(t0 + 60, 120, 120, 120, end="stop")
    world.sync(sid, lines, t0 + 450)
    assert paid() == 0
    assert phone_index.read(world.folder)[sid]["due"]
    if reply:  # the answer on the PC counts the whole gap, the phone's in it
        world.add(live, talk(t0, reply)[2:])
    world.settle(t0 + 2000)
    assert paid() == (9 if reply else 6)
    world.settle(at(25, 9))
    assert paid() == (9 if reply else 6)
    assert not phone_index.read(world.folder)[sid]["due"]


def test_time_the_pc_counted_is_not_paid_again(world: World) -> None:
    t0 = at(24, 10)
    world.pc(t0, 300, 300, end="stop")
    sid, lines = sid_at(t0 + 480, "bbbb"), talk(t0 + 480, 240, end="stop")
    world.sync(sid, lines, t0 + 4000)
    assert paid() == 12  # 10:00-10:10 and 10:08-10:12


@pytest.mark.parametrize("held", [False, True])
def test_a_handover_goes_on_with_the_same_clock(world: World, held: bool) -> None:
    t0 = at(24, 10)
    if held:
        world.pc(t0 - 60)
    sid, lines = sid_at(t0, "bbbb"), talk(t0, 90, 100, end="handover")
    world.sync(sid, lines, t0 + 200)
    assert paid() == (0 if held else 3)
    assert resume.latest_today(world.folder, "20261024") is not None
    world.add(sid, [{"type": "resume", "t": t0 + 200, "pending_at": None}])
    world.add(sid, talk(t0 + 220, 80, end="stop")[1:])
    world.settle(t0 + 4000)
    world.settle(at(25, 9))
    assert paid() == 4  # 270 s
    late = [*lines, *talk(t0 + 400, 100)[1:]]
    assert world.sync(sid, late, at(25, 9)) == len(late)
    assert paid() == 4  # the phone went on after the handover: kept aside
    assert len(list((world.folder.parent / "phone_refused").iterdir())) == 1


def test_the_phones_open_session_never_hides_the_pcs(world: World) -> None:
    mine = world.pc(at(24, 10), 30)
    t0 = at(24, 11)
    world.sync(sid_at(t0, "bbbb"), talk(t0, 30), t0 + 60)
    found = resume.latest_today(world.folder, "20261024")
    assert found is not None
    assert found.stem == mine


def test_lines_the_pc_may_not_count_go_aside(world: World) -> None:
    t0 = at(24, 10)
    good = talk(t0, 90, end="stop")
    good[0]["carry_in"] = 59.0
    lines: Lines = [
        {"type": "tutor", "t": t0, "turn": TURN},  # before the start
        *good[:2],
        {"type": "start", "card": "c2", "t": t0},
        {"type": "credit", "recorded": True, "minutes": 60, "block": 60},
        {"type": "phone_busy", "spans": [], "settled": None},
        {"type": "surprise"},
        {"type": "learner", "text": "no time"},
        {"type": "learner", "t": t0 + 1, "text": "x" * phone_take.MAX_LINE},
        *good[2:],
    ]
    sid = sid_at(t0, "bbbb")
    raw: list[Any] = [*lines, "text"]
    assert world.sync(sid, raw, t0 + 4000) == len(raw)
    assert world.sync(sid, raw, t0 + 4000) == len(raw)
    assert paid() == 1  # 90 s, without the phone's own carry_in
    aside = world.folder.parent / "phone_refused" / f"{sid}.{DEV}.jsonl"
    assert len(aside.read_text().splitlines()) == 8


def test_another_devices_id_and_lines_of_the_future_do_not_mix(world: World) -> None:
    t0 = at(24, 10)
    mine = world.pc(t0, 90, end="stop")
    before = world.text(mine)
    phone_take.take(world.folder, mine, DEV, {1: talk(t0, 9)[0]}, t0 + 4000)
    assert world.text(mine) == before
    lines = talk(t0 + 600, 100, 100)
    assert world.sync(sid_at(t0 + 600, "bbbb"), lines, t0 + 750) == 4


def test_a_restart_on_the_phone_excuses_only_a_reply_in_flight(world: World) -> None:
    t0 = at(24, 10)
    lines = talk(t0)
    lines.append({"type": "resume", "t": t0 + 3000})  # no pending_at: the old rule
    lines += talk(t0 + 3010)[1:]
    lines.insert(3, {"type": "learner", "t": t0 + 3005, "text": ANSWER})
    world.sync(
        sid_at(t0, "bbbb"), [*lines, {"type": "stop", "t": t0 + 3011}], t0 + 9000
    )
    assert paid() == 0


@pytest.mark.parametrize("cut", [0.0, 0.3, 0.6, 0.9, 1.0])
@pytest.mark.parametrize("step", ["aside", "append", "index", "pay", "paid"])
def test_a_crash_at_any_step_pays_once(
    world: World, monkeypatch: pytest.MonkeyPatch, step: str, cut: float
) -> None:
    """The process dies in ``step``; ``cut``: how much of an append landed."""
    t0 = at(24, 10)
    world.pc(at(24, 9), 45, end="stop")
    lines = [*talk(t0, 90, 100, 110, end="stop"), {"type": "surprise"}]
    sid = sid_at(t0, "bbbb")
    real = phone_take._append

    def torn(path: Path, events: Any) -> None:
        if (path.parent.name == phone_take.REFUSED) != (step == "aside"):
            real(path, events)
            return
        text = "".join(json.dumps(e) + "\n" for e in events)
        path.parent.mkdir(exist_ok=True)
        with path.open("a") as handle:
            handle.write(text[: int(len(text) * cut)])
        raise KeyboardInterrupt

    def die(*_a: object, **_k: object) -> bool:
        raise KeyboardInterrupt

    def pays_then_dies(sid: str) -> bool:
        state = resume.replay(world.folder / f"{sid}.jsonl")
        assert state is not None
        world.engine._credit(state.unrecorded, sid)
        raise KeyboardInterrupt

    with monkeypatch.context() as patch:
        if step in {"aside", "append"}:
            patch.setattr(phone_take, "_append", torn)
        elif step == "index":
            patch.setattr(phone_index, "write", die)
        else:
            patch.setattr(
                world.engine, "pay_phone", die if step == "pay" else pays_then_dies
            )
        with pytest.raises(KeyboardInterrupt):
            world.sync(sid, lines, t0 + 4000)
    for _ in range(2):
        world.sync(sid, lines, t0 + 5000)
    world.settle(at(25, 9))
    assert paid() == 5  # 45 s + 300 s, the part minutes joined


def test_a_failed_write_is_paid_by_a_later_round(
    world: World, monkeypatch: pytest.MonkeyPatch
) -> None:
    t0 = at(24, 10)
    sid, lines = sid_at(t0, "bbbb"), talk(t0, 120, end="stop")
    with monkeypatch.context() as patch:
        patch.setattr("tutor.credit.read_key", lambda _path: None)
        world.sync(sid, lines, t0 + 4000)
    assert paid() == 0
    assert phone_index.read(world.folder)[sid]["due"]
    world.settle(t0 + 4060)
    assert paid() == 2
    assert not phone_index.read(world.folder)[sid]["due"]


@pytest.mark.parametrize("seed", range(40))
def test_any_mix_pays_the_time_studied_and_no_more(world: World, seed: int) -> None:
    """Random days: cards on the PC, sessions on the phone, uploads in parts."""
    rng = random.Random(seed)
    t, phone, studied = at(24, 9), {}, []
    for i in range(7):
        gaps = [rng.uniform(5, 170) for _ in range(rng.randint(0, 3))]
        studied.append((t, t + sum(gaps)))
        tag = f"{i:04x}"
        if rng.random() < 0.5:
            world.pc(t, *gaps, tag=tag, end=rng.choice(["", "stop", "next_card"]))
        else:
            phone[sid_at(t, tag)] = talk(t, *gaps, end=rng.choice(["", "stop"]))
        t += sum(gaps) + rng.uniform(61, 900)
        for sid in sorted(phone):  # sent in order, one after the other
            part = rng.randint(0, len(phone[sid]))
            if world.sync(sid, phone[sid][:part], t) < len(phone[sid]):
                break
        assert paid() <= sum(b - a for a, b in joined(studied)) // 60
    for now in (t + 9000, at(25, 9)):
        for sid in sorted(phone):
            world.sync(sid, phone[sid], now)
    total = sum(b - a for a, b in joined(studied))
    # The phone's last session may still grow: its part minute waits.
    assert total // 60 - 1 <= paid() <= total // 60


def test_nothing_after_a_handover_in_the_same_upload_counts(world: World) -> None:
    t0 = at(24, 10)
    handed = talk(t0, 90, end="handover")
    lines = [*handed, {"type": "learner", "t": t0 + 100, "text": ANSWER}]
    sid = sid_at(t0, "bbbb")
    assert world.sync(sid, lines, t0 + 4000) == len(lines)
    assert world.text(sid).count('"learner"') == 1


def test_a_session_nobody_spoke_in_holds_nothing(world: World) -> None:
    t0 = at(24, 10)
    world.add(sid_at(t0, "aaaa"), talk(t0)[:1])
    sid = sid_at(t0, "bbbb")
    world.sync(sid, talk(t0, 90, end="stop"), t0 + 100)
    assert paid() == 1
    assert not phone_index.read(world.folder)[sid]["due"]
    assert phone_take.judged(world.folder, sid, talk(t0), t0) is None  # PC only
    assert EngagementClock(t0).open_window(pending=False) is None  # never asked


def test_an_unreadable_index_is_made_anew(
    world: World, caplog: pytest.LogCaptureFixture
) -> None:
    (world.folder.parent / phone_index.NAME).write_text("{")
    assert phone_index.read(world.folder) == {}
    assert "unreadable" in caplog.text


def test_minutes_of_a_phone_session_of_today_show_at_once(world: World) -> None:
    today = time.strftime("%Y%m%d")
    noon = time.mktime(time.strptime(f"{today}12", "%Y%m%d%H"))
    sid = f"{today}-120000-bbbb"
    world.engine.time = lambda: noon + 600
    world.add(sid, talk(noon, 90, 90, end="stop"))  # ``add`` pays it
    assert world.engine.minutes_today == 3
