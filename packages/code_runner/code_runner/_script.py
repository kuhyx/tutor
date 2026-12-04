"""Run a whole Python script (a lab) in the sandbox and keep what it printed."""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
import tempfile
from typing import TYPE_CHECKING

from code_runner._languages import MEGABYTE, PYTHON
from code_runner._model import Limits
from code_runner._sandbox import WORK, execute

if TYPE_CHECKING:
    from code_runner._run import Box

SCRIPT_FILE = "lab.py"
SCRIPT_LIMITS = Limits(timeout_s=30.0)
SCRIPT_MEMORY = 1024 * MEGABYTE


@dataclass(frozen=True)
class ScriptResult:
    returncode: int
    timed_out: bool
    stdout: str
    stderr: str
    ms: float


def run_script(
    code: str,
    *,
    limits: Limits = SCRIPT_LIMITS,
    memory_bytes: int = SCRIPT_MEMORY,
    box: Box = execute,
) -> ScriptResult:
    """Run ``code`` as ``python3 -I -B lab.py`` in a fresh scratch dir.

    No network, read-only ``/usr`` (so system packages such as numpy
    import), ``limits`` and ``memory_bytes`` as for a solution.
    """
    binary = PYTHON.resolve()
    with tempfile.TemporaryDirectory(prefix="code-runner-") as tmp:
        scratch = Path(tmp)
        (scratch / SCRIPT_FILE).write_text(code, encoding="utf-8")
        done = box(
            [str(binary), *PYTHON.flags, f"{WORK}/{SCRIPT_FILE}"],
            scratch,
            limits,
            memory_bytes,
            PYTHON.ro_binds(binary),
        )
    return ScriptResult(
        done.returncode, done.timed_out, done.stdout, done.stderr, done.elapsed_ms
    )
