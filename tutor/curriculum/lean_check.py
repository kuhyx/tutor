# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Compile the Lean 4 proofs on drafted cards against Mathlib.

A subject whose ``profile.json`` says ``"code_check": "lean"`` gets every
card ``code`` compiled before ``vet`` keeps the card: a proof Lean refuses
(or one that leans on ``sorry``) goes back to the model with Lean's own
error, like any broken card rule.

The toolchain lives outside the repo: elan in ``~/.elan`` and a Lake
project that requires Mathlib in :data:`PROJECT` (``TUTOR_LEAN_DIR``
overrides it). With the warm REPL built (``lean_repl``), each card is
checked on its own in a process that loaded Mathlib once, so cards vetted
side by side never wait for a compile of the whole set. Without it, one
check compiles the whole batch in one file, each card in its own
``namespace``, so Mathlib is loaded once (about 15 s), and maps each Lean
message back to its card by line.
"""

from __future__ import annotations

import logging
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
from typing import Any, Final

from tutor.curriculum import lean_repl
from tutor.curriculum.errors import MODEL_ERROR, RequestError

PROJECT: Final = Path(
    os.environ.get("TUTOR_LEAN_DIR", Path.home() / ".cache/tutor/lean/tutorlean")
)
LAKE: Final = Path.home() / ".elan/bin/lake"
TIMEOUT_S: Final = 900
CARD_TIMEOUT_S: Final = 300  # one card in the warm REPL
LEAN: Final = "lean"
"""The ``profile.json`` ``code_check`` value that turns the check on."""

_HEAD: Final = "import Mathlib\n"
_IMPORT = re.compile(r"^\s*import\s.*$", re.MULTILINE)
# A proof that skips its own work: Lean only warns on these, or allows them.
_CHEAT = re.compile(r"\b(sorry|admit|axiom|native_decide)\b")
_MSG = re.compile(
    r"^card\.lean:(?P<line>\d+):\d+: (?P<sev>error|warning)", re.MULTILINE
)
_SORRY: Final = "declaration uses 'sorry'"
_MAX_WHY: Final = 600
_logger = logging.getLogger(__name__)


def wanted(profile: dict[str, Any] | None) -> bool:
    """Whether the subject's profile asks for Lean-checked card code."""
    return (profile or {}).get("code_check") == LEAN


def _lake() -> str:
    """The ``lake`` binary; a missing toolchain fails the draft visibly."""
    found = shutil.which("lake") or (str(LAKE) if LAKE.exists() else None)
    if found is None or not (PROJECT / "lakefile.toml").exists():
        msg = (
            f"Lean is not installed: need elan's lake and a Mathlib project "
            f"in {PROJECT} (set TUTOR_LEAN_DIR)"
        )
        raise RequestError(MODEL_ERROR, msg)
    return found


def _body(code: str) -> str:
    """The card's code without its ``import`` lines (the file imports once)."""
    return _IMPORT.sub("", code).strip("\n")


def _compile(text: str) -> tuple[int, str]:
    """Run Lean on ``text`` in the project: (exit code, its messages)."""
    lake = _lake()
    with tempfile.NamedTemporaryFile(
        "w", suffix=".lean", dir=PROJECT, prefix="tutor_check_", delete=False
    ) as handle:
        handle.write(text)
        path = Path(handle.name)
    try:
        run = subprocess.run(
            [lake, "env", "lean", str(path)],
            cwd=PROJECT,
            capture_output=True,
            text=True,
            timeout=TIMEOUT_S,
            check=False,
        )
    except subprocess.TimeoutExpired as err:
        msg = f"Lean took over {TIMEOUT_S} s on {text.count(chr(10))} lines"
        raise RequestError(MODEL_ERROR, msg) from err
    finally:
        path.unlink(missing_ok=True)
    return run.returncode, (run.stdout + run.stderr).replace(str(path), "card.lean")


def _messages(out: str) -> list[tuple[int, str, str]]:
    """Lean's messages: (line, severity, text with its continuation lines)."""
    hits = list(_MSG.finditer(out))
    found = []
    for n, hit in enumerate(hits):
        end = hits[n + 1].start() if n + 1 < len(hits) else len(out)
        found.append((int(hit["line"]), hit["sev"], out[hit.start() : end].strip()))
    return found


def _fails(sev: str, text: str) -> bool:
    return sev == "error" or _SORRY in text or "declaration uses `sorry`" in text


def _warm(code: str) -> str | None:
    """Check one card in the warm REPL: why it fails, or None."""
    lake = _lake()
    try:
        said = lean_repl.run(_body(code), lake, PROJECT, CARD_TIMEOUT_S)
    except lean_repl.CrashedError as err:
        _logger.warning("lean REPL failed (%s): compiling the card cold", err)
        return _single(code)
    except TimeoutError as err:
        raise RequestError(MODEL_ERROR, str(err)) from err
    bad = []
    for m in said:
        sev, text = str(m.get("severity")), str(m.get("data", ""))
        pos = m.get("pos") if isinstance(m.get("pos"), dict) else {}
        if _fails(sev, text):
            bad.append(
                f"line {pos.get('line', 0)}:{pos.get('column', 0)}: {sev}: {text}"
            )
    return "\n".join(bad)[:_MAX_WHY] if bad else None


def _batch(codes: dict[str, str]) -> dict[str, str] | None:
    """One compile of every card; None when a message lands outside them all."""
    lines = [_HEAD.rstrip("\n")]
    spans: list[tuple[str, int, int, int]] = []  # cid, first, last, offset
    for n, (cid, code) in enumerate(codes.items()):
        lines.append(f"namespace TutorCard{n}")
        first = len(lines) + 1
        lines += _body(code).split("\n")
        spans.append((cid, first, len(lines), first - 1))
        lines.append(f"end TutorCard{n}")
    rc, out = _compile("\n".join(lines) + "\n")
    why: dict[str, str] = {}
    for line, sev, text in _messages(out):
        if not _fails(sev, text):
            continue
        owner = next((s for s in spans if s[1] <= line <= s[2]), None)
        if owner is None:  # an unclosed comment or namespace ran past its card
            return None
        cid, _, _, offset = owner
        local = text.replace(f"card.lean:{line}:", f"line {line - offset}:", 1)
        why[cid] = (why.get(cid, "") + "\n" + local).strip()[:_MAX_WHY]
    if rc != 0 and not why:
        _logger.warning("lean failed with no card message: %s", out[-_MAX_WHY:])
        return None
    return why


def _single(code: str) -> str | None:
    """Compile one card on its own: why it fails, or None."""
    rc, out = _compile(_HEAD + _body(code) + "\n")
    bad = [
        text.replace(f"card.lean:{line}:", f"line {line - 1}:", 1)  # past the import
        for line, sev, text in _messages(out)
        if _fails(sev, text)
    ]
    if bad:
        return "\n".join(bad)[:_MAX_WHY]
    return f"Lean exited {rc}: {out.strip()[-_MAX_WHY:]}" if rc else None


def check(codes: dict[str, str]) -> dict[str, str]:
    """Card id -> why its Lean proof fails; ids not listed compiled clean.

    An empty ``code`` fails: a Lean-checked subject asked for a proof.
    """
    why: dict[str, str] = {}
    todo: dict[str, str] = {}
    for cid, code in codes.items():
        cheat = _CHEAT.search(code)
        if not code.strip():
            why[cid] = "no Lean proof in `code`; this subject needs one per card"
        elif cheat:
            why[cid] = f"the Lean proof uses `{cheat[1]}`; prove it for real"
        else:
            todo[cid] = code
    if not todo:
        return why
    if lean_repl.ready():
        _lake()  # a missing toolchain fails visibly, as below
        found = {cid: w for cid, code in todo.items() if (w := _warm(code))}
        why.update({cid: f"Lean refused the proof: {w}" for cid, w in found.items()})
        return why
    found = _batch(todo)
    if found is None:  # one card broke the shared file: compile each alone
        _logger.warning("lean batch unreadable: compiling %d cards alone", len(todo))
        found = {cid: w for cid, code in todo.items() if (w := _single(code))}
    why.update({cid: f"Lean refused the proof: {w}" for cid, w in found.items()})
    return why
