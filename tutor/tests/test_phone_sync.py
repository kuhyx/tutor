# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""What the phone sends to the PC, against a sealed fake database."""

from __future__ import annotations

import asyncio
import base64
import json
import time
from types import SimpleNamespace
from typing import TYPE_CHECKING, Any

from crdt_sync import E2eKey
import pytest

from tutor.phone import uplink
from tutor.phone.sync import PhoneSync
from tutor.relay import e2e
from tutor.relay.rtdb import RtdbError
from tutor.tests._cur import card, make_ctx, subject
from tutor.tests._fake_rtdb import AUTH, DB, ROOT, TEST_KEY, FakeRtdb

if TYPE_CHECKING:
    from pathlib import Path

SID = "20261227-101500-ab12"
LOGIN: dict[str, Any] = {
    "v": 1,
    "database_url": DB,
    "id_token": AUTH,
    "expires_at_ms": 0,
    "key": base64.b64encode(TEST_KEY).decode(),
    "passphrase": None,
    "namespace": "",
}
DEV = "0b6f2c1e-8f2a-4c1d-9e3b-7a5d4c3b2a10"


class Curriculum:
    """The parts of ``CurriculumSync`` an adoption touches."""

    def __init__(self) -> None:
        self.lock, self.forgot = asyncio.Lock(), []

    def forget(self, name: str) -> None:
        self.forgot.append(name)

    async def sync(self) -> None:
        """Nothing to publish."""


def database() -> FakeRtdb:
    """A database sealed as the app seals it: ``LOGIN``'s key is the master."""
    fake = FakeRtdb()
    fake.sealer = e2e.Sealer(E2eKey.from_bytes(TEST_KEY).cipher())
    return fake


def phone(root: Path, fake: FakeRtdb) -> PhoneSync:
    """A sync on ``root``'s one subject, logged in to ``fake``."""
    ctx, _ = make_ctx(root)
    subject(ctx, found={"c1": card("a", 1)})
    folder = root / "sessions"
    folder.mkdir(exist_ok=True)
    engine = SimpleNamespace(ctx=ctx, store=SimpleNamespace(root=root), session_id=None)
    wiring = SimpleNamespace(
        engine=engine,
        worker=DEV,
        now=time.time,
        publisher=SimpleNamespace(sessions_dir=folder),
    )
    relay: Any = SimpleNamespace(
        w=wiring, curriculum=Curriculum(), inbox=SimpleNamespace(idle=lambda: True)
    )
    sync = PhoneSync(relay, fake.client())
    sync.log_in(uplink.Login.parse(LOGIN))
    return sync


def test_lines_go_once_and_are_cleared_when_taken(tmp_path: Path) -> None:
    fake = database()
    sync = phone(tmp_path, fake)
    path = tmp_path / "sessions" / f"{SID}.jsonl"
    path.write_text('{"type":"start"}\n{"type":"stop"}\n{"cut', encoding="utf-8")
    node = f"{ROOT}/phone/{DEV}/sessions/{SID}"
    assert sync.status()["pending"]["sessions"] == 1
    assert asyncio.run(sync.sync())
    assert fake.get(node) == {"l00001": {"type": "start"}, "l00002": {"type": "stop"}}
    assert sync.status()["pending"]["sessions"] == 0  # the cut line is not counted
    fake.set(f"{ROOT}/phone/{DEV}/taken/{SID}", {"n": 2})
    assert asyncio.run(sync.sync())
    assert fake.get(node) is None


def test_a_new_subject_is_one_change_set_and_waits_for_the_pc(tmp_path: Path) -> None:
    fake = database()
    sync = phone(tmp_path, fake)
    assert asyncio.run(sync.sync())
    assert asyncio.run(sync.sync())
    sent = fake.get(f"{ROOT}/phone/{DEV}/subjects/car")
    assert len(sent) == 1
    (change,) = sent.values()
    assert change["new"] is True
    assert change["cards"]["c1"].get("base") is None
    assert fake.get(f"{ROOT}/subjects") is None
    state = json.loads((tmp_path / "phone_sync.json").read_text("utf-8"))
    assert AUTH not in str(state)


@pytest.mark.parametrize("path", ["live", "subjects/car/meta", f"phone/{DEV}/taken/x"])
def test_the_phone_writes_nothing_of_the_pcs(path: str) -> None:
    async def attempt() -> None:
        db = await uplink.connect(uplink.Login.parse(LOGIN), DEV, FakeRtdb().client())
        with pytest.raises(RtdbError, match="does not write there"):
            await db.delete(path)

    asyncio.run(attempt())


@pytest.mark.parametrize(
    ("path", "value"),
    [("live", {"a": 1}), (f"phone/{DEV}/sessions/{SID}", {"n": 1})],
)
def test_the_phone_patches_only_its_own_entries(
    path: str, value: dict[str, Any]
) -> None:
    async def attempt() -> None:
        db = await uplink.connect(uplink.Login.parse(LOGIN), DEV, database().client())
        with pytest.raises(RtdbError, match="does not write"):
            await db.patch(path, value)

    asyncio.run(attempt())
