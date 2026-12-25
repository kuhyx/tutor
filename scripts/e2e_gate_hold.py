#!/usr/bin/python3
# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Does the real gate hold the tutor on the screen, and give the PC back?

The production gate (real HARD lock, real global grab) with leetcode-guard's real
``exercise_hold``, on that repo's hidden desktop: a private Xvfb with a real i3.
A stand-in window plays the tutor, a signed ledger in a scratch home pays it.
Clicks go through xdotool. The first failed check ends the run with exit 1.

    (cd ~/src/leetcode-guard/app &&
        dart build cli -t bin/exercise_hold.dart -o build/hold)
    export PYTHONPATH=.               # where the gate is not installed
    scripts/e2e_gate_hold.py hold     # held, back, held again, the hold killed
    scripts/e2e_gate_hold.py credit   # held, then the credit lands

Screenshots stay only with ``E2E_DIR=<folder>``.
"""

from __future__ import annotations

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
from typing import TYPE_CHECKING, Any

import e2e_evening_driver as driver

sys.path.append(str(Path.home() / "src/leetcode-guard/scripts"))
from hold_desk import Desk

if TYPE_CHECKING:
    from collections.abc import Callable

REPO = Path(__file__).resolve().parent.parent
LOCKED = "the lock is back, i3's shortcuts too"


def _i3(kind: str) -> dict[str, Any]:
    """What the hidden i3 answers (``DISPLAY`` picks it, ``I3SOCK`` is a trap)."""
    env = {key: value for key, value in os.environ.items() if key != "I3SOCK"}
    done = subprocess.run(
        ["/usr/bin/i3-msg", "-t", kind],
        env=env,
        capture_output=True,
        text=True,
        check=True,
    )
    answer: dict[str, Any] = json.loads(done.stdout)
    return answer


def _mode() -> str:
    return str(_i3("get_binding_state")["name"])


def _tutors() -> list[bool]:
    """Every tutor window: does it, or a box around it, have the full screen?"""
    found: list[bool] = []

    def walk(node: dict[str, Any], *, full: bool) -> None:
        full = full or (node["type"] != "workspace" and bool(node["fullscreen_mode"]))
        if node.get("window_properties", {}).get("class") == "tutor":
            found.append(full)
        for child in [*node["nodes"], *node["floating_nodes"]]:
            walk(child, full=full)

    walk(_i3("get_tree"), full=False)
    return found


def _wait(lock: driver.Scripted, ready: Callable[[], bool], message: str) -> None:
    """Keep Tk alive until ``ready``, for 12 s at most."""
    end = time.monotonic() + 12
    while not ready() and time.monotonic() < end:
        lock.root.update()
        time.sleep(0.05)
    driver.expect(ok=ready(), message=f"{message} (mode={_mode()} full={_tutors()})")


def _held() -> bool:
    return _mode() == "exercise" and _tutors() == [True]


def held(lock: driver.Scripted, label: str) -> None:
    """One tutor window in fullscreen, no grab, no shortcut, no browser."""
    _wait(lock, _held, f"{label}: one tutor window is held")
    driver.expect(ok=not driver.grab_held(), message=f"{label}: the grab is released")
    subprocess.run(["/usr/bin/xdotool", "key", "super+2", "super+shift+q"], check=True)
    time.sleep(0.5)
    driver.expect(ok=_held(), message=f"{label}: i3's shortcuts are dead")
    driver.expect(ok=not driver.OPENED.exists(), message=f"{label}: no browser")
    driver.expect(ok=lock.strip is not None, message=f"{label}: the strip is up")
    driver.shot(label)


def back(lock: driver.Scripted) -> None:
    """The strip's back button works over the held window."""
    driver.back_click(lock)
    _wait(lock, lambda: lock.strip is None and _mode() == "default", LOCKED)
    driver.relocked(lock)


def killed(lock: driver.Scripted) -> None:
    """The hold dies: the browser opens and i3's shortcuts work again."""
    subprocess.run(
        ["/usr/bin/pkill", "-9", "-P", str(os.getpid()), "-f", "exercise_hold"],
        check=True,
    )
    _wait(lock, driver.OPENED.exists, "killed: the browser opened")
    driver.expect(ok=_mode() == "default", message="killed: i3's shortcuts work")
    driver.expect(ok=lock.strip is not None, message="killed: the strip is still up")


def _run_gate(name: str) -> None:
    """The gate itself, in its own process on the hidden desktop."""
    first = [
        (1500, lambda lk: driver.at_t0(lk, f"{name}-t0")),
        (200, driver.open_click),
        (200, lambda lk: held(lk, f"{name}-held")),
    ]
    driver.seed(5, 1)
    driver.WATCHDOG_MS = 50_000
    driver.PLANS["credit"] = [*first, (200, driver.credit_now)]
    driver.PLANS["hold"] = [
        *first,
        (200, back),
        (200, driver.open_click),
        (200, lambda lk: held(lk, "hold-again")),
        (200, killed),
        (200, driver.credit_now),
    ]
    driver.run_plan(name)


def main(name: str) -> int:
    """Start the desktop, run the gate on it, and look at what is left."""
    with tempfile.TemporaryDirectory(prefix="gate-hold-") as folder:
        scratch = Path(folder)
        for part in ("home/src", "run", "data", "bin"):
            (scratch / part).mkdir(parents=True, mode=0o700)
        (scratch / "home/src/leetcode-guard").symlink_to(
            Path.home() / "src/leetcode-guard"
        )
        (scratch / "hmac.key").write_text("e2e-test-key-not-the-real-one\n")
        scripts = {
            "bin/xdg-open": 'echo "$1" >> "$E2E_DIR/opened.txt"',
            "tutor": "exec xterm -class tutor -title Tutor -e sleep 600",
        }
        for path, line in scripts.items():
            (scratch / path).write_text(f"#!/bin/sh\n{line}\n")
            (scratch / path).chmod(0o755)
        desk = Desk(scratch)
        env = {
            **desk.env,
            "I3SOCK": "/the/real/desktop",  # what a hidden gate inherits
            "HOME": str(scratch / "home"),
            "PATH": f"{scratch}/bin:{os.environ['PATH']}",
            "PYTHONPATH": str(REPO),
            "PYTHONUSERBASE": str(Path.home() / ".local"),
            "GATELOCK_RUNTIME_DIR": str(scratch / "run"),
            "TUTOR_DATA": str(scratch / "data"),
            "TUTOR_KEY": str(scratch / "hmac.key"),
            "EXERCISE_TUTOR": str(scratch / "tutor"),
            "E2E_DIR": os.environ.get("E2E_DIR", str(scratch)),
        }
        try:
            done = subprocess.run(
                [sys.executable, __file__, "--gate", name],
                env=env, stdout=subprocess.PIPE, text=True, check=False,
            )  # fmt: skip
            time.sleep(1)
            mode = desk.i3("-t", "get_binding_state")["name"]
        finally:
            desk.close()
    sys.stdout.write(done.stdout)
    ok = "EXIT=0" in done.stdout and mode == "default"
    sys.stdout.write(f"{'PASS' if ok else 'FAIL'} {name}: i3 is in mode {mode}\n")
    return 0 if ok else 1


if __name__ == "__main__":
    if sys.argv[1] == "--gate":
        _run_gate(sys.argv[2])
    else:
        sys.exit(main(sys.argv[1]))
