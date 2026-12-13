# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The server's flag fixer: each flagged card is fixed as soon as it is flagged.

Every :data:`POLL_S` it reads the open flags (``curriculum.flag_scan``) and
starts one worker per module that has any and none running yet. A worker
fixes that module's flagged cards one at a time (``curriculum.flag_fix``),
so a second fix sees the cards the first one added; modules run side by
side. It skips a module a redraft run still holds. Each model call first
waits until no learner reply is in flight; after each fix the curriculum is
synced, which publishes the card to the phone. A fix that raises (model or
Lean toolchain down) marks nothing: its card waits :data:`RETRY_S`, then is
tried again.
"""

from __future__ import annotations

import asyncio
import logging
import os
import time
from typing import TYPE_CHECKING, Final

from tutor.curriculum import flag_fix, flag_scan
from tutor.curriculum.redraft import run
from tutor.relay import hooks
from tutor.relay.redraft_task import SWITCH_ENV

if TYPE_CHECKING:
    from collections.abc import Callable

    from tutor.curriculum.context import Context
    from tutor.relay.context import Wiring
    from tutor.relay.curriculum_sync import CurriculumSync

POLL_S: Final = 5.0
RETRY_S: Final = 600.0
_logger = logging.getLogger(__name__)


class FlagWork:
    """The module workers of one server."""

    def __init__(
        self, wiring: Wiring, curriculum: CurriculumSync, busy: Callable[[], bool]
    ) -> None:
        """``busy``: a learner's reply is in flight (``CardWork.busy``)."""
        self.w, self.curriculum, self.busy = wiring, curriculum, busy
        self.workers: dict[str, asyncio.Task[None]] = {}
        self._failed: dict[tuple[str, str], float] = {}  # card -> monotonic time

    def wait(self) -> None:
        """Block (a fix thread) until no reply is in flight."""
        while self.busy():
            time.sleep(1.0)

    def _todo(self, ctx: Context, module: str | None = None) -> list[flag_scan.Flagged]:
        """Open flagged cards (of ``subject/module``), minus held and resting ones."""
        held = {u.name for u in run.pending(ctx)}
        now = time.monotonic()
        return [
            f
            for f in flag_scan.open_cards(ctx)
            if f"{f.subject}/{f.module}" not in held
            and (module is None or f"{f.subject}/{f.module}" == module)
            and now - self._failed.get((f.subject, f.card), -RETRY_S) >= RETRY_S
        ]

    async def once(self) -> list[str]:
        """Start a worker for each module with open flags; returns their names."""
        ctx = self.w.engine.ctx
        started = []
        for flagged in await asyncio.to_thread(self._todo, ctx):
            name = f"{flagged.subject}/{flagged.module}"
            if name in self.workers:
                continue
            task = asyncio.create_task(self._module(name), name=f"flagfix-{name}")
            self.workers[name] = task
            task.add_done_callback(self._ended)
            started.append(name)
        return started

    def _ended(self, task: asyncio.Task[None]) -> None:
        """Forget a finished worker, so new flags in its module start one again."""
        name = task.get_name().removeprefix("flagfix-")
        if self.workers.get(name) is task:
            del self.workers[name]

    async def _module(self, name: str) -> None:
        """Fix the module's flagged cards one at a time until none is open."""
        ctx = self.w.engine.ctx
        while todo := await asyncio.to_thread(self._todo, ctx, name):
            flagged = todo[0]
            try:
                await asyncio.to_thread(flag_fix.fix, ctx, flagged, self.wait)
            except hooks.BASE_ERRORS as err:
                _logger.warning("flag fix of %s/%s failed: %s", name, flagged.card, err)
                self._failed[(flagged.subject, flagged.card)] = time.monotonic()
                continue
            try:
                await self.curriculum.sync()
            except hooks.BASE_ERRORS as err:
                _logger.warning("sync after a flag fix failed: %s", err)

    async def run(self) -> None:
        """Forever; ``TUTOR_CARD_WORK=off`` (the E2E sandbox) ends it at once."""
        if os.environ.get(SWITCH_ENV) == "off":
            return
        while True:
            await asyncio.sleep(POLL_S)
            try:
                await self.once()
            except hooks.BASE_ERRORS as err:
                _logger.warning("flag scan failed: %s", err)
