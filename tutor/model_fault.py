# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A model call that fails is filed on the shared app-errors board, once.

Two faults, both reported to the spool of kuhy's app-errors pipeline (utils
``DOCS-app-errors.md``; the PC ingest turns an entry into a todoImplementer
fix task) as app ``tutor``, repo ``kuhyx/tutor``:

* **The model sandbox will not start.** ``scripts/tutor_model_sandbox.sh`` and
  ``tutor_model_netfence.sh`` name themselves on stderr (``tutor_model_netfence:
  the egress filter did not load; not starting``). :meth:`Monitor.stderr_line`
  sees that line through the SDK's ``stderr`` callback (installed by
  ``TutorSession``) and files :data:`SANDBOX_KIND`, plus one desktop toast that
  is an icon only (textgate: no words). Every call fails until the PC is fixed
  or restarted, so the toast and the entry come once per *streak*: until the
  next model call succeeds (:meth:`Monitor.succeeded`).
* **Any other model failure** (CLI died, error result, timeout, no start) is
  filed as :data:`ERROR_KIND`, with no toast. An API outage is not a fault
  (``ClaudeUnavailableError``: the app already shows it) and is never filed.
  Nor is a CLI that ends while the PC shuts down or restarts
  (:func:`pc_stopping`): systemd's SIGTERM killed it, not a bug.

A scratch run — ``TUTOR_DATA`` (a data copy: tests, the E2E and slot
harnesses) or ``ANTHROPIC_BASE_URL`` (the CLI talks to a stub or gateway, not
Anthropic) set in the process — only logs its model faults; it never files
them and shows no toast.

Reporting never raises into the model path. The reporter is gatelock's
(``gatelock.error_report.Reporter``): it dedupes, caps per minute and writes
``$XDG_STATE_HOME/app-errors-spool/tutor.jsonl``.
"""

from __future__ import annotations

from dataclasses import dataclass, field
import logging
import os
import shutil
import subprocess
from typing import TYPE_CHECKING, Any, Final

from gatelock.error_report import Reporter

from tutor import backend_mode
from tutor.outage import ClaudeUnavailableError

if TYPE_CHECKING:
    from collections.abc import Callable
    from pathlib import Path

APP: Final = "tutor"
REPO: Final = "kuhyx/tutor"
SANDBOX_KIND: Final = "model.sandbox"
ERROR_KIND: Final = "model.error"
# The CLI gave up on the model's structured output (``free_schema``).
SCHEMA_MARK: Final = "error_max_structured_output_retries"
# The CLI ended the turn without any structured output (``session.TutorSession.ask``).
NO_OUTPUT_MARK: Final = "no structured output"
SCHEMA_MARKS: Final = (SCHEMA_MARK, NO_OUTPUT_MARK)
# The scripts' own stderr prefixes: the sandbox wrapper and the egress fence.
_SANDBOX_MARKS: Final = ("tutor_model_netfence", "tutor_model_sandbox")
_TOAST_ICON: Final = "system-reboot"
_TOAST_GLYPH: Final = "⟳"  # a pictogram summary: notify-send needs one
_TOAST_TIMEOUT: Final = 10
_DETAIL: Final = 120
_STATE_TIMEOUT: Final = 2  # seconds; the answer takes about 2 ms
_logger = logging.getLogger(__name__)


def live_process() -> bool:
    """True only for the live tutor process (no scratch data, no API stub).

    A scratch run sets ``TUTOR_DATA`` (tests, ``scripts/e2e_sandbox.sh``,
    ``scripts/lc_live_e2e.sh``) or ``ANTHROPIC_BASE_URL`` (the CLI talks to a
    stub or gateway, not Anthropic). The free backend sets
    ``ANTHROPIC_BASE_URL`` only in the CLI child's env via
    ``tutor/free_options.py``, not in the tutor's own ``os.environ``.
    """
    return not (os.environ.get("TUTOR_DATA") or os.environ.get("ANTHROPIC_BASE_URL"))


def pc_stopping(
    run: Callable[..., Any] = subprocess.run,
    which: Callable[[str], str | None] = shutil.which,
) -> bool:
    """True while the PC shuts down or restarts; False when systemd cannot tell."""
    binary = which("systemctl")
    if binary is None:  # the phone, a container
        return False
    try:
        done = run(
            [binary, "is-system-running"],
            check=False,
            capture_output=True,
            text=True,
            timeout=_STATE_TIMEOUT,
        )
    except OSError, subprocess.SubprocessError:
        _logger.warning("cannot tell whether the PC is stopping", exc_info=True)
        return False
    return bool(done.stdout.strip() == "stopping")


class SandboxStartError(RuntimeError):
    """The model sandbox (bubblewrap wrapper or network fence) did not start."""


def notify_argv(binary: str) -> list[str]:
    """``notify-send`` with a restart icon, critical urgency and no words."""
    return [binary, "-a", APP, "-u", "critical", "-i", _TOAST_ICON, _TOAST_GLYPH]


def send_toast(
    run: Callable[..., Any] = subprocess.run,
    which: Callable[[str], str | None] = shutil.which,
) -> None:
    """Show the restart-icon toast; skipped without ``notify-send``, never raises."""
    binary = which("notify-send")
    if binary is None:
        return
    try:
        run(notify_argv(binary), check=False, timeout=_TOAST_TIMEOUT)
    except OSError, subprocess.SubprocessError:
        _logger.warning("the sandbox-fault toast was not shown", exc_info=True)


def _line(err: BaseException) -> str:
    """``Type: first line of the message``, short (the board groups on it)."""
    first = (str(err).strip().splitlines() or [""])[0][:_DETAIL]
    return f"{type(err).__name__}: {first}".rstrip(": ")


@dataclass
class Monitor:
    """Files model faults; one toast and one sandbox entry per failure streak.

    ``spool`` (None: the user's ``app-errors-spool``), ``notify``, ``live`` and
    ``stopping`` are test seams: tests point them at a temp dir and recorders.
    With no explicit ``spool``, a scratch run (``live()`` false) only logs.
    """

    spool: Path | None = None
    notify: Callable[[], None] = send_toast
    live: Callable[[], bool] = live_process
    stopping: Callable[[], bool] = pc_stopping
    _sandbox_down: bool = field(default=False, init=False)
    _reporter: Any = field(default=None, init=False, repr=False)

    def _scratch(self) -> bool:
        """A scratch run with no explicit spool: faults are logged only."""
        return self.spool is None and not self.live()

    def _report(self, kind: str, error: object) -> None:
        """Hand ``error`` to the spool reporter; its failures stay in the log."""
        if self._scratch():
            _logger.warning("model fault not filed (scratch run): %s %s", kind, error)
            return
        try:
            if self._reporter is None:
                args: dict[str, Any] = {"mark": "tutor/"}
                if self.spool is not None:
                    args["spool"] = self.spool
                self._reporter = Reporter(APP, REPO, **args)
            self._reporter.report(kind, error)
        except Exception:  # pylint: disable=broad-exception-caught
            _logger.exception("model fault not reported")

    def stderr_line(self, line: str) -> None:
        """One line of the model CLI's stderr (the SDK's ``stderr`` callback)."""
        if self._sandbox_down or not any(mark in line for mark in _SANDBOX_MARKS):
            return
        self._sandbox_down = True
        _logger.error("model sandbox did not start: %s", line.strip())
        self._report(SANDBOX_KIND, SandboxStartError(line.strip()))
        if self._scratch():
            return
        try:
            self.notify()
        except Exception:  # pylint: disable=broad-exception-caught
            _logger.exception("the sandbox-fault toast failed")

    def failed(self, err: BaseException) -> None:
        """A model call failed with ``err``: file it, unless it is already filed."""
        if self._sandbox_down or isinstance(err, ClaudeUnavailableError):
            return  # the sandbox entry covers it / an outage is not a fault
        if backend_mode.free() and any(m in str(err) for m in SCHEMA_MARKS):
            # The free model's output, not a tutor fault (``free_schema``).
            _logger.warning("free schema failure not filed: %s", err)
            return
        if self.stopping():
            _logger.warning("model fault not filed (the PC is stopping): %s", err)
            return
        self._report(ERROR_KIND, _line(err))

    def succeeded(self) -> None:
        """A model call answered: the next sandbox failure is a new streak."""
        self._sandbox_down = False


#: The process's monitor; tests replace it (``conftest.fault``).
MONITOR: Monitor = Monitor()


def watch(chained: Callable[[str], None] | None = None) -> Callable[[str], None]:
    """SDK ``stderr`` callback: the monitor sees each line, then ``chained``."""

    def on_line(line: str) -> None:
        MONITOR.stderr_line(line)
        if chained is not None:
            chained(line)

    return on_line
