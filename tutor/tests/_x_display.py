# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""One Tk root for the GUI tests, on a screen of their own; no Xvfb means skip.

On his own screen each root took the focus for about 0.1 s, and the keys he
typed then were lost (2027-01-02).
"""

from __future__ import annotations

import atexit
import functools
import shutil
import subprocess
import tkinter as tk

import pytest

NO_XVFB = "no Xvfb (package xorg-server-xvfb)"


@functools.cache
def private_display() -> str:
    """The name of an Xvfb screen that lives as long as this test process."""
    server = subprocess.Popen(
        # Also gone when a worker is killed, which runs no ``atexit``.
        [
            *("setpriv", "--pdeathsig", "TERM", "Xvfb", "-displayfd", "1"),
            *("-screen", "0", "3840x2160x24", "-nolisten", "tcp"),
        ],
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        text=True,
    )
    assert server.stdout is not None
    with server.stdout as out:
        name = f":{out.readline().strip()}"

    def stop() -> None:
        server.terminate()
        server.wait()

    atexit.register(stop)
    return name


def open_root() -> tk.Tk:
    """A Tk root on the private screen, whatever ``DISPLAY`` says."""
    if shutil.which("Xvfb") is None:
        pytest.skip(NO_XVFB)
    return tk.Tk(screenName=private_display())
