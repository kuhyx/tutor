# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""open_root: a Tk root when a display answers, a skip when none does."""

from __future__ import annotations

import tkinter as tk

import pytest

from tutor.tests import _x_display


def test_no_display_variable_skips(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("DISPLAY", raising=False)
    with pytest.raises(pytest.skip.Exception, match="no X display"):
        _x_display.open_root()


def test_a_display_that_answers_nothing_skips(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("DISPLAY", ":0")

    def dead() -> None:
        msg = 'couldn\'t connect to display ":0"'
        raise tk.TclError(msg)

    monkeypatch.setattr(tk, "Tk", dead)
    with pytest.raises(pytest.skip.Exception, match="couldn't connect"):
        _x_display.open_root()


def test_a_working_display_returns_the_root(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("DISPLAY", ":0")
    root = object()
    monkeypatch.setattr(tk, "Tk", lambda: root)
    assert _x_display.open_root() is root
