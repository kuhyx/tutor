# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""open_root: a Tk root on a private screen, never on the one he works on."""

from __future__ import annotations

import os
import shutil
import tkinter as tk
from typing import Any

import pytest

from tutor.tests import _x_display


def test_without_xvfb_it_skips(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(shutil, "which", lambda _name: None)
    with pytest.raises(pytest.skip.Exception, match="no Xvfb"):
        _x_display.open_root()


def test_the_root_is_never_on_the_display_that_is_set(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    """2027-01-02: 128 windows in 6 hours took the keyboard from him."""
    monkeypatch.setenv("DISPLAY", ":0")
    monkeypatch.setattr(tk, "Tk", lambda **options: options)
    options: Any = _x_display.open_root()
    assert options["screenName"] not in {":0", ":"}


def test_all_roots_of_a_run_share_one_screen() -> None:
    first, second = _x_display.open_root(), _x_display.open_root()
    try:
        assert first.winfo_server() == second.winfo_server()
        assert first.call("winfo", "screen", ".") == second.call("winfo", "screen", ".")
    finally:
        first.destroy()
        second.destroy()


def test_no_test_knows_his_display() -> None:
    """A test that opens a window without ``open_root`` fails; it does not show."""
    assert "DISPLAY" not in os.environ
