# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Take in what a phone's tutor did while this PC was unreachable.

Changed subjects first (``phone/<device>/subjects/<subj>/<ulid>``, merged by
:mod:`tutor.phone_subjects`), so that the sessions' row tags find their cards;
each is answered ``taken/<ulid>`` = ``{"rev","conflict","at"}``. The PC also
publishes ``phone/profile``, which the phone teaches with while this is off.

The phone writes ``phone/<device>/sessions/<sid>/l00001..``, one transcript
line each. This side checks and appends them (:mod:`tutor.phone_take`), pays
their minutes with its own clock, then answers ``phone/<device>/taken/<sid>``
= ``{"n": lines}``: that many are on this PC's disk, so the phone may delete
them. Pay that is held or failed is tried again each round without the phone.

Everything runs on the event loop, between two steps of the live engine.
"""

from __future__ import annotations

import asyncio
import logging
import re
from typing import TYPE_CHECKING, Any, Final

from tutor import history, phone_index, phone_subjects, phone_take
from tutor.curriculum.ids import valid_id
from tutor.phone.units import base_hash
from tutor.relay import e2e, hooks
from tutor.relay.protocol import DEV

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.relay.context import Wiring

ROOT: Final = "phone"
PERIOD: Final = 60.0  # s between rounds; the stream wakes one at once
_ULID: Final = re.compile(r"[0-9A-Za-z_-]{1,64}", re.ASCII)
_LINE: Final = re.compile(r"l(\d{5})", re.ASCII)
_logger = logging.getLogger(__name__)


def _node(value: object) -> dict[str, Any]:
    return value if isinstance(value, dict) else {}


def _opened(sealer: e2e.Sealer, parts: list[str], node: object) -> object:
    """``node`` with its sealed units opened; anything not sealed is dropped.

    The plain client also returns unsealed nodes, which anyone who can write
    the database (no passphrase) could have made.
    """
    kind = sealer.classify(parts).kind
    if kind == "struct" and isinstance(node, dict):
        out = {k: _opened(sealer, [*parts, k], v) for k, v in node.items()}
        return {k: v for k, v in out.items() if v is not None}
    path = "/".join(parts)
    if kind == "unit" and isinstance(node, dict):
        if isinstance(node.get(e2e.SEALED), str):
            # Only the sealed part: fields beside it would override what it holds.
            return sealer.open(path, {e2e.SEALED: node[e2e.SEALED]})
    _logger.warning("phone node %s is not sealed, dropped", path)
    return None


class PhoneIntake:
    """The PC's side of ``phone/``; does nothing while that is empty."""

    def __init__(self, wiring: Wiring) -> None:
        """Take in for ``wiring``'s engine."""
        self.w = wiring
        self._one = asyncio.Lock()

    async def sync(self) -> None:
        """One round: each phone's subjects, then its sessions, then what is due."""
        async with self._one:
            tree = await self._read()
            for dev in sorted(d for d in tree if DEV.fullmatch(d)):
                await self._subjects(dev, _node(tree[dev]))
                await self._sessions(dev, _node(tree[dev]))
            self._due()
            await self._profile(_node(tree.get("profile")))

    async def _read(self) -> dict[str, Any]:
        sealer = self.w.rtdb.sealer
        if sealer is None:  # locked: nothing can be trusted yet
            return {}
        raw = await self.w.rtdb.at(e2e.ROOT).get(ROOT)
        return _node(_opened(sealer, [ROOT], raw)) if raw else {}

    async def before_resume(self, sid: str) -> None:
        """Take in first: the phone may just have handed ``sid`` over.

        Also for a session already here, or its last lines would later go aside
        behind the PC's turns. A failure leaves what is on disk.
        """
        known = (self._folder / f"{sid}.jsonl").is_file()
        if known and sid not in phone_index.read(self._folder):
            return  # a session of this PC's own
        try:
            await self.sync()
        except hooks.BASE_ERRORS as err:
            _logger.warning("phone take-in before resuming %s failed: %s", sid, err)

    async def run(self) -> None:
        """A round every :data:`PERIOD` s, forever."""
        while True:
            try:
                await self.sync()
            except hooks.BASE_ERRORS as err:
                _logger.warning("phone take-in failed, tried again: %s", err)
            await asyncio.sleep(PERIOD)

    async def _subjects(self, dev: str, node: dict[str, Any]) -> None:
        taken = _node(node.get("taken"))
        subjects = _node(node.get("subjects"))
        for subject in sorted(s for s in subjects if valid_id(s)):
            changes = _node(subjects[subject])
            for ulid in sorted(u for u in changes if _ULID.fullmatch(u)):
                if ulid in taken:
                    continue
                answer = phone_subjects.take(
                    self.w.engine.ctx.subjects,
                    subject,
                    dev,
                    ulid,
                    changes[ulid],
                    int(self.w.now() * 1000),
                )
                await self.w.rtdb.put(f"{ROOT}/{dev}/taken/{ulid}", answer)

    async def _profile(self, published: dict[str, Any]) -> None:
        store = self.w.engine.ctx.subjects
        profiles = {
            subject: raw
            for subject in store.subjects()
            if (raw := store.profile_raw(subject)) is not None
        }
        sha = base_hash(profiles)
        if sha == published.get("sha") or not (profiles or published):
            return
        node = {"v": 1, "sha": sha, "profile": profiles}
        await self.w.rtdb.put(f"{ROOT}/profile", node)

    async def _sessions(self, dev: str, node: dict[str, Any]) -> None:
        taken = _node(node.get("taken"))
        sessions = _node(node.get("sessions"))
        for sid in sorted(s for s in sessions if history.SESSION_ID.fullmatch(s)):
            lines = {
                int(found[1]): line
                for key, line in _node(sessions[sid]).items()
                if (found := _LINE.fullmatch(key))
            }
            have = phone_take.take(self._folder, sid, dev, lines, self.w.now())
            if have > int(_node(taken.get(sid)).get("n", 0)):
                self._settle(sid, dev)
                out = phone_take.refused_count(self._folder, sid, dev)
                await self.w.rtdb.put(
                    f"{ROOT}/{dev}/taken/{sid}", {"n": have, "refused": out}
                )

    def _due(self) -> None:
        for sid, entry in sorted(phone_index.read(self._folder).items()):
            if entry["due"]:
                self._settle(sid, entry["dev"])

    def _settle(self, sid: str, dev: str) -> None:
        phone_take.settle(self._folder, sid, dev, self.w.now(), self.w.engine.pay_phone)

    @property
    def _folder(self) -> Path:
        return self.w.engine.store.root / "sessions"
