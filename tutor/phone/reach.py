# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Whether Claude can answer now, found out in at most two seconds.

Offline, the Claude CLI retries for minutes before it gives up. On the phone
the small model should take over at once, so a TCP connection is tried first
(``outage.probe``), and a missing login counts as "Claude cannot answer" too.
"""

from __future__ import annotations

import concurrent.futures
import logging
import os
from pathlib import Path
import socket
import time
from typing import TYPE_CHECKING, Final

from tutor import outage

if TYPE_CHECKING:
    from collections.abc import Callable

HOST: Final = ("api.anthropic.com", 443)
CAP_S: Final = 2.0  # DNS has no timeout of its own, so the thread is capped
FRESH_S: Final = 10.0
SPAN_S: Final = 60  # what the learner is told: try again in a minute
LOGIN_WORDS: Final = ("/login", "not logged in", "invalid api key", "oauth token")
_logger = logging.getLogger(__name__)
_pool = concurrent.futures.ThreadPoolExecutor(8, thread_name_prefix="reach")


def _connects() -> bool:
    try:
        socket.create_connection(HOST, timeout=CAP_S).close()
    except OSError as err:
        _logger.warning("Claude is not reachable: %s", err)
        return False
    return True


def logged_in() -> bool:
    """Whether the phone's Claude CLI has a login (its content is not read)."""
    if os.environ.get("CLAUDE_CODE_OAUTH_TOKEN"):
        return True
    where = os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude"
    return (Path(where) / ".credentials.json").is_file()


def login_failed(text: str) -> bool:
    """Whether the CLI's error ``text`` says that it needs a login."""
    low = text.lower()
    return any(word in low for word in LOGIN_WORDS)


class Reach:
    """The probe, its answer kept for :data:`FRESH_S`."""

    def __init__(self, connects: Callable[[], bool] = _connects) -> None:
        """Nothing known yet."""
        self._connects = connects
        self._online = False
        self._at = float("-inf")

    def online(self) -> bool:
        """Whether Claude's host takes a connection (at most :data:`CAP_S`)."""
        if time.monotonic() - self._at >= FRESH_S:
            try:
                self._online = _pool.submit(self._connects).result(CAP_S)
            except TimeoutError:
                _logger.warning("Claude's host gave no answer in %.0f s", CAP_S)
                self._online = False
            self._at = time.monotonic()
        return self._online

    def check(self, now: float) -> None:
        """``outage.probe``.

        Raises:
            ClaudeUnavailableError: No login, or no connection.
        """
        until = int(now) + SPAN_S
        if not logged_in():
            raise outage.ClaudeUnavailableError(outage.NOT_LOGGED_IN, until)
        if not self.online():
            raise outage.ClaudeUnavailableError(outage.NETWORK, until)
