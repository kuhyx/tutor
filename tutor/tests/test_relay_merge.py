# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A merge over the relay: the sources leave every device, Home's pick follows."""

from __future__ import annotations

import asyncio
from typing import TYPE_CHECKING

from tutor.curriculum import absorb, archive, merge, merge_cli
from tutor.curriculum.subject_store import write_json
from tutor.relay.curriculum_sync import CurriculumSync
from tutor.tests._cur import T0, card, make_ctx, module, review, subject, taught
from tutor.tests._fake_rtdb import FakeRtdb
from tutor.tests._relay_support import engine, wiring
from tutor.tests.test_relay_lanes import Rig, run

if TYPE_CHECKING:
    from pathlib import Path

ROOT = "tutor/v1-e2e"
PICK = f"{ROOT}/prefs/current_subject"


def _two(root: Path) -> None:
    ctx, _ = make_ctx(root)
    for n, name in enumerate(("car", "bike")):
        mods = [module(f"{name}-a", status="ready")]
        subject(ctx, name, modules=mods, found={f"{name}-1": card(f"{name}-a", 1)})
        meta = ctx.subjects.need_meta(name)
        meta.created = T0 + n
        ctx.subjects.commit(name, meta)


def _merge(root: Path) -> None:
    ctx, _ = make_ctx(root)
    merged, parts, before = merge_cli.prepare(
        ctx, "wheels", "Wheels", None, ["car", "bike"]
    )
    merge_cli.apply(ctx, merged, parts, before)


def test_the_running_worker_removes_the_sources_and_repoints_home(
    tmp_path: Path,
) -> None:
    eng, _ = engine(tmp_path)
    data = tmp_path / "data"
    _two(data)

    async def script(rig: Rig) -> None:
        await rig.server.sync()  # both published
        assert rig.fake.get(f"{ROOT}/subjects/car/meta") is not None
        catalog = rig.fake.get(f"{ROOT}/rev/catalog")
        rig.fake.set(PICK, "car")
        _merge(data)
        await rig.server.sync()
        assert rig.fake.get(f"{ROOT}/subjects/car") is None
        assert rig.fake.get(f"{ROOT}/subjects/bike") is None
        assert rig.fake.get(f"{ROOT}/subjects/wheels/meta/title") == "Wheels"
        assert rig.fake.get(f"{ROOT}/rev/catalog") == catalog + 1
        assert rig.fake.get(PICK) == "wheels"

    run(eng, script)


def test_a_restarted_worker_still_removes_them_and_repoints_home(
    tmp_path: Path,
) -> None:
    eng, _ = engine(tmp_path)
    data = tmp_path / "data"
    _two(data)
    _merge(data)  # while the worker was down: the source files are gone
    fake = FakeRtdb()
    for name in ("car", "bike"):
        fake.set(f"{ROOT}/subjects/{name}/meta/rev", 1)
    fake.set(PICK, "bike")
    sync = CurriculumSync(wiring(fake, eng))

    async def go() -> None:
        await sync.startup()
        await sync.w.rtdb.aclose()

    asyncio.run(go())
    assert fake.get(f"{ROOT}/subjects/car") is None
    assert fake.get(f"{ROOT}/subjects/bike") is None
    assert fake.get(f"{ROOT}/subjects/wheels/meta/title") == "Wheels"
    assert fake.get(PICK) == "wheels"


def test_copied_history_is_pushed_once_under_its_own_device(tmp_path: Path) -> None:
    eng, _ = engine(tmp_path)
    data = tmp_path / "data"
    _two(data)
    ctx, _ = make_ctx(data)
    taught(ctx, "bike", "bike-1", T0)
    review(ctx, "bike", "bike-1", T0 + 1, 3)
    merged, parts, before = merge_cli.prepare(ctx, "car", "C", None, ["car", "bike"])
    merge_cli.apply(ctx, merged, parts, before)
    fake = FakeRtdb()

    async def restart() -> None:
        sync = CurriculumSync(wiring(fake, eng))
        await sync.startup()
        await sync.push()
        await sync.w.rtdb.aclose()

    asyncio.run(restart())
    by_worker, by_phone = (absorb.merged_dev("car", d) for d in (ctx.device, "d1"))
    (lesson,) = fake.get(f"{ROOT}/log/{by_worker}").values()
    assert lesson == {"k": "taught", "s": "car", "c": "bike-1", "at": T0}
    (recall,) = fake.get(f"{ROOT}/log/{by_phone}").values()
    assert (recall["k"], recall["s"], recall["r"]) == ("review", "car", 3)
    # Another start knows what is there, and sends nothing again.
    sent = fake.get(f"{ROOT}/log")
    eid = next(iter(sent[by_phone]))
    fake.set(f"{ROOT}/log/{by_phone}/{eid}", "mark")
    asyncio.run(restart())
    assert fake.get(f"{ROOT}/log/{by_phone}/{eid}") == "mark"


def test_home_pick_is_left_alone_unless_it_was_merged_away(tmp_path: Path) -> None:
    eng, _ = engine(tmp_path)
    data = tmp_path / "data"
    _two(data)
    fake = FakeRtdb()
    sync = CurriculumSync(wiring(fake, eng))
    write_json(data / merge.MAP_FILE, {"gone": "car", "lost": "nowhere", "old": "bike"})
    archive.subject_archive({"subject": "bike"}, eng.ctx)

    async def picks() -> list[bool]:
        out = []
        for pick in (None, "Not An Id", "car", "other", "lost", "old", "gone"):
            fake.set(PICK, pick)
            out.append(await sync.repoint())
        await sync.w.rtdb.aclose()
        return out

    # unset, junk, a live subject, never merged, target gone, target archived
    assert asyncio.run(picks()) == [False] * 6 + [True]
    assert fake.get(PICK) == "car"
