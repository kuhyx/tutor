# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The tunnel to the other PC's tutor, and when its signed rows are asked for."""

from __future__ import annotations

from contextlib import contextmanager
import os
from pathlib import Path
from typing import TYPE_CHECKING, Any, Self

import httpx
import pytest

from tutor import peer, peer_pages, signed_state
from tutor.__main__ import main as tutor_main
from tutor.local_guard import LocalGuard

if TYPE_CHECKING:
    from collections.abc import Iterator

EMPTY: dict[str, Any] = {"ledger": [], "module_state": [], "review_due": []}


class Clock:
    """Seconds that only move when told."""

    def __init__(self) -> None:
        self.now = 0.0

    def __call__(self) -> float:
        return self.now


class Other:
    """The other PC's server: what it was asked, and what it says next."""

    def __init__(self) -> None:
        self.asked: list[httpx.Request] = []
        self.status = 200

    def __call__(self, request: httpx.Request) -> httpx.Response:
        self.asked.append(request)
        if self.status == 0:
            msg = "refused"
            raise httpx.ConnectError(msg)
        return httpx.Response(self.status, json=EMPTY, headers={"ETag": '"one"'})


@pytest.fixture
def other() -> Other:
    return Other()


@pytest.fixture
def client(other: Other) -> httpx.Client:
    return httpx.Client(transport=httpx.MockTransport(other), base_url="http://other")


@pytest.fixture
def taken(monkeypatch: pytest.MonkeyPatch) -> list[object]:
    """Every state that was taken in; the first one changes a file."""
    states: list[object] = []

    def absorb(state: object) -> bool:
        states.append(state)
        return len(states) == 1

    monkeypatch.setattr(signed_state, "absorb", absorb)
    return states


def test_ssh_ends_when_it_can_not_serve_the_port(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setenv("XDG_RUNTIME_DIR", "/run/me")
    line = peer.command("desktop")
    assert line[0] == "ssh"
    assert line[-3:] == ["-L", "/run/me/tutor-peer.sock:127.0.0.1:8778", "desktop"]
    assert "ExitOnForwardFailure=yes" in line
    assert "StreamLocalBindUnlink=yes" in line  # a killed ssh leaves its socket
    monkeypatch.delenv("XDG_RUNTIME_DIR")
    assert peer.link() == Path(f"/run/user/{os.getuid()}/tutor-peer.sock")


def test_the_window_is_open_while_its_browser_lives(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("TUTOR_DESKTOP_PROFILE", str(tmp_path))
    assert not peer.window_open()
    lock = tmp_path / "SingletonLock"
    lock.symlink_to(f"my-laptop-{os.getpid()}")
    assert peer.window_open()
    lock.unlink()
    lock.symlink_to("my-laptop-999999999")
    assert not peer.window_open()


def test_it_asks_every_time_the_window_is_open_and_else_now_and_then(
    other: Other, client: httpx.Client, taken: list[object]
) -> None:
    clock, windows = Clock(), [False]
    mirror = peer.Mirror(client, busy=lambda: windows[0], clock=clock)
    mirror.tick()
    clock.now = peer.IDLE_S - 1
    mirror.tick()
    assert len(other.asked) == 1
    windows[0] = True
    mirror.tick()
    assert len(other.asked) == 2
    windows[0] = False
    clock.now += peer.IDLE_S
    mirror.tick()
    assert taken == [EMPTY] * 3


def test_after_the_whole_ledger_only_what_is_new(
    other: Other, client: httpx.Client, taken: list[object]
) -> None:
    mirror = peer.Mirror(client, busy=lambda: True, clock=Clock())
    mirror.tick()
    other.status = 304
    mirror.tick()
    first, second = other.asked
    assert first.url.path == signed_state.PATH
    assert first.url.params["since"] == ""
    assert second.url.params["since"] > "2026"
    assert second.headers["if-none-match"] == '"one"'
    assert len(taken) == 1


def test_a_failure_is_said_once_and_asked_again(
    other: Other,
    client: httpx.Client,
    taken: list[object],
    caplog: pytest.LogCaptureFixture,
) -> None:
    clock = Clock()
    mirror = peer.Mirror(client, busy=lambda: False, clock=clock)
    other.status = 0
    mirror.tick()
    mirror.tick()  # at once, not after the idle time
    assert [r.getMessage() for r in caplog.records] == [
        "the other PC's state was not taken in: ConnectError: refused"
    ]
    other.status = 503
    mirror.tick()
    assert "503" in caplog.records[-1].getMessage()
    other.status = 200
    mirror.tick()
    mirror.tick()
    assert (len(other.asked), len(taken)) == (4, 1)


class Ssh:
    """An ssh that lives for some ticks, then ends with 255."""

    def __init__(self, ticks: int = 0) -> None:
        self.ticks = ticks
        self.ended = False

    def __enter__(self) -> Self:
        return self

    def __exit__(self, *_exc: object) -> None:
        assert self.ended

    def poll(self) -> int | None:
        self.ticks -= 1
        return None if self.ticks >= 0 else 255

    def wait(self) -> int:
        return 255

    def terminate(self) -> None:
        self.ended = True


@pytest.fixture
def home(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    monkeypatch.setattr(Path, "home", lambda: tmp_path)
    return tmp_path


def test_it_mirrors_until_ssh_ends(home: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    peer.peer_file().parent.mkdir(parents=True)
    peer.peer_file().write_text("desktop\n", encoding="utf-8")
    assert peer.peer_file().is_relative_to(home)
    started: list[list[str]] = []
    ticks: list[str] = []
    slept: list[float] = []
    ports: list[int] = []
    ssh = Ssh(ticks=2)

    def popen(line: list[str]) -> Ssh:
        started.append(line)
        return ssh

    @contextmanager
    def served(app: object, port: int) -> Iterator[None]:
        assert isinstance(app, LocalGuard)
        ports.append(port)
        yield

    monkeypatch.setattr(peer.subprocess, "Popen", popen)
    monkeypatch.setattr(peer.Mirror, "tick", lambda _: ticks.append("state"))
    monkeypatch.setattr(peer_pages.Copy, "tick", lambda _: ticks.append("page"))
    monkeypatch.setattr(peer_pages, "served", served)
    monkeypatch.setattr(peer.time, "sleep", slept.append)
    assert tutor_main(["peer"]) == 255
    assert started == [peer.command("desktop")]
    assert (ticks, ssh.ended) == (["state", "page"] * 2, True)
    assert ports == [peer.PORT]
    assert slept == [peer.TICK_S] * 2


@pytest.mark.usefixtures("home")
def test_without_the_other_pc_s_name_it_says_how_to_give_it(
    caplog: pytest.LogCaptureFixture,
) -> None:
    assert tutor_main(["peer"]) == os.EX_USAGE
    assert ".config/failover/peer" in caplog.text
