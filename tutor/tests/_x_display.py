# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""One Tk root for the GUI tests; no usable X display means skip, not error."""

from __future__ import annotations

import logging
import os
import tkinter as tk

import pytest

NO_DISPLAY = "no X display (run under xvfb-run)"
log = logging.getLogger(__name__)


def open_root() -> tk.Tk:
    """A Tk root on the test display, or skip the test when there is none.

    ``DISPLAY`` can be set to a server that is gone (a stale ``:0`` left by an
    old session): then ``tk.Tk()`` raises ``TclError``, which is the same
    situation as no display, so it skips too.
    """
    if not os.environ.get("DISPLAY"):
        pytest.skip(NO_DISPLAY)
    try:
        return tk.Tk()
    except tk.TclError as exc:
        log.warning("Tk could not open DISPLAY=%s: %s", os.environ["DISPLAY"], exc)
        pytest.skip(f"{NO_DISPLAY}: {exc}")
