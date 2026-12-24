# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Hold the tutor on the screen while study mode is on (kuhy, 2026-12-24).

Study mode used to leave the whole PC open beside the tutor page. leetcode-guard
has a program that keeps one tutor window in fullscreen with i3's shortcuts off
(its ``DOCS-unclosable-screen.md``); this module starts and stops it.

Without that program, or without the ``exercise`` mode in the i3 config,
:meth:`TutorHold.ready` says no and the page opens as before.

The pipe to its stdin is the safety line: the hold ends when the pipe closes, so
a gate that dies, however it dies, gives the PC back.
"""

from __future__ import annotations

import logging
import os
from pathlib import Path
import subprocess
from typing import TYPE_CHECKING, Final

if TYPE_CHECKING:
    from collections.abc import Callable

    After = Callable[[int, Callable[[], None]], object]  # ``root.after``

PROGRAM: Final = (
    Path.home() / "src/leetcode-guard/app/build/hold/bundle/bin/exercise_hold"
)
HOME_ROUTE: Final = "/"
ANSWER_S: Final = 2.0
"""i3 answers in well under 0.1 s; this runs once per press, on the Tk thread."""
WATCH_MS: Final = 250
_logger: Final = logging.getLogger(__name__)


class TutorHold:
    """Starts and stops the one ``exercise_hold`` of this gate."""

    def __init__(self, program: Path = PROGRAM) -> None:
        """Nothing runs until :meth:`start`."""
        self._program = program
        self._broken = False
        self._process: subprocess.Popen[bytes] | None = None

    @property
    def active(self) -> bool:
        """Whether the screen is held now."""
        return self._process is not None and self._process.poll() is None

    def ready(self) -> bool:
        """Whether a hold can work here: built, never failed, and i3 is set up."""
        if self._broken or not self._program.is_file():
            return False
        return _run(str(self._program), "--check") == 0

    def start(self, after: After, on_lost: Callable[[], None]) -> bool:
        """Hold the tutor; ``on_lost`` runs if the hold ends by itself."""
        self.stop()
        try:
            process = subprocess.Popen(
                [str(self._program), "--tutor", HOME_ROUTE],
                stdin=subprocess.PIPE,
                env=_own_display(),
            )
        except OSError:
            _logger.exception("could not start the held screen")
            self._broken = True
            return False
        self._process = process

        def look() -> None:
            if self._process is not process:
                return  # stopped on purpose
            status = process.poll()
            if status is None:
                after(WATCH_MS, look)
                return
            _logger.warning("the held screen ended with %d; going on plain", status)
            self._give_up()
            on_lost()

        after(WATCH_MS, look)
        return True

    def stop(self) -> None:
        """Let go of the screen. Idempotent; never waits (the Tk thread)."""
        process, self._process = self._process, None
        if process is None:
            return
        if process.stdin is not None:
            process.stdin.close()
        process.terminate()

    def _give_up(self) -> None:
        """It failed: never again in this gate, and i3's shortcuts work again."""
        self._broken = True
        self.stop()
        _run("i3-msg", 'mode "default"')


def _own_display() -> dict[str, str]:
    """The environment without ``I3SOCK``: ``i3-msg`` then asks ``DISPLAY``'s i3.

    A gate on a hidden display inherits the socket of the real desktop, and
    would hold that screen.
    """
    return {name: value for name, value in os.environ.items() if name != "I3SOCK"}


def _run(*command: str) -> int | None:
    """The exit code, or ``None`` when there was no answer."""
    try:
        return subprocess.run(
            command,
            check=False,
            capture_output=True,
            timeout=ANSWER_S,
            env=_own_display(),
        ).returncode
    except (OSError, subprocess.SubprocessError) as exc:
        _logger.warning("no answer from %s: %r", command[0], exc)
        return None
