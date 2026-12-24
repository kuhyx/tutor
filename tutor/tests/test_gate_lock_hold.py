# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The gate's open-tutor flow where the tutor can be held on the screen."""

from __future__ import annotations

from typing import TYPE_CHECKING

import pytest

from tutor import gate_open
from tutor.tests import _gate_lock_support as support

if TYPE_CHECKING:
    from types import SimpleNamespace

    from tutor import gate_lock

rig = support.rig
_hold = support.hold
_session = support.session


@pytest.fixture(autouse=True)
def can_hold(rig: SimpleNamespace, monkeypatch: pytest.MonkeyPatch) -> None:
    del rig  # it installs the fake first
    monkeypatch.setattr(support.FakeHold, "can", True)


def _opened(lock: gate_lock.EveningLock) -> None:
    support.buttons(lock).open_button.invoke()


def test_the_tutor_is_held_and_no_browser_opens() -> None:
    urls: list[str] = []
    lock = support.make_lock(opener=support.recorder(urls))
    _opened(lock)
    assert _session(lock).log == ["suspend held"]
    assert _hold(lock).active
    assert not _session(lock).vt_freed
    assert lock.strip is not None
    _opened(lock)  # a second press: it is on the screen already
    assert not urls


def test_back_to_lock_lets_go_of_the_screen() -> None:
    lock = support.make_lock()
    _opened(lock)
    lock.back_to_lock()
    assert not _hold(lock).active
    assert _session(lock).log == ["suspend held", "resume"]


def test_the_credit_lets_go_of_the_screen(rig: SimpleNamespace) -> None:
    lock = support.make_lock()
    _opened(lock)
    rig.watch["on_credit"]()
    assert not _hold(lock).active
    assert lock.exit_code == 0


def test_a_hold_that_does_not_start_opens_the_browser(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(support.FakeHold, "starts", False)
    urls: list[str] = []
    lock = support.make_lock(opener=support.recorder(urls))
    _opened(lock)
    assert urls == [gate_open.TUTOR_URL]
    assert _session(lock).vt_freed
    assert lock.strip is not None


def _lose(lock: gate_lock.EveningLock) -> None:
    hold = _hold(lock)
    hold.active = False
    assert hold.lost is not None
    hold.lost()


def test_a_lost_hold_goes_on_in_the_browser() -> None:
    urls: list[str] = []
    lock = support.make_lock(opener=support.recorder(urls))
    _opened(lock)
    _lose(lock)
    assert urls == [gate_open.TUTOR_URL]
    assert _session(lock).vt_freed
    assert lock.strip is not None


def test_a_lost_hold_without_a_browser_locks_again() -> None:
    lock = support.make_lock(
        opener=lambda _u: gate_open.LaunchResult(ok=False, reason="x")
    )
    _opened(lock)
    _lose(lock)
    assert _session(lock).log == ["suspend held", "resume"]
    assert lock.strip is None


def test_the_demo_never_takes_the_screen() -> None:
    lock = support.make_lock(production=False)
    _opened(lock)
    assert _session(lock).log == ["suspend"]
    assert not _hold(lock).active
