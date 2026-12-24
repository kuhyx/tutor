# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The page from the copy on this PC, the rest from the other one."""

from __future__ import annotations

import asyncio
import http.client
from pathlib import Path
import socket
from typing import TYPE_CHECKING

import httpx
import pytest
from starlette.responses import PlainTextResponse
from starlette.testclient import TestClient

from tutor import peer_pages

if TYPE_CHECKING:
    from collections.abc import AsyncIterator

# The conftest puts a refusal in its place for the time of each test.
REAL_SEND = httpx.AsyncHTTPTransport.handle_async_request


class Other:
    """The other PC's server: what it was asked."""

    def __init__(self) -> None:
        self.asked: list[tuple[str, str, bytes, httpx.Headers]] = []
        self.gone = False

    async def __call__(self, request: httpx.Request) -> httpx.Response:
        if self.gone:
            msg = "no tunnel"
            raise httpx.ConnectError(msg)
        body = await request.aread()
        target = request.url.raw_path.decode()
        self.asked.append((request.method, target, body, request.headers))

        async def parts() -> AsyncIterator[bytes]:
            yield b"from "
            yield b"far"

        headers = {"ETag": '"far"', "Connection": "close", "X-Kept": "yes"}
        return httpx.Response(201, headers=headers, content=parts())


@pytest.fixture
def other() -> Other:
    return Other()


@pytest.fixture
def copy(tmp_path: Path) -> Path:
    """A copy with a page and one asset with a space in its name."""
    (tmp_path / "secret").write_text("not a page file", encoding="utf-8")
    folder = tmp_path / "copy"
    (folder / "assets").mkdir(parents=True)
    (folder / "index.html").write_text("near page", encoding="utf-8")
    (folder / "assets" / "a b.txt").write_text("near asset", encoding="utf-8")
    return folder


@pytest.fixture
def page(copy: Path, other: Other) -> TestClient:
    far = httpx.AsyncClient(transport=httpx.MockTransport(other))
    return TestClient(peer_pages.Page(copy, far))


def test_the_page_s_files_come_from_the_copy(page: TestClient, other: Other) -> None:
    first = page.get("/app/")
    assert (first.status_code, first.text) == (200, "near page")
    assert first.headers["cache-control"] == "no-cache"
    again = page.get("/app/", headers={"If-None-Match": first.headers["etag"]})
    assert again.status_code == 304
    assert page.get("/app/assets/a%20b.txt").text == "near asset"
    assert page.head("/app/index.html").status_code == 200
    assert other.asked == []


@pytest.mark.parametrize(
    ("method", "path"),
    [
        ("GET", "/api/state?since=1&x=a%20b"),
        ("GET", "/app"),
        ("GET", "/app/sync-credentials"),  # not a file, so never answered here
        ("GET", "/app/assets"),  # a folder
        ("GET", "/app/..%2Fsecret"),
        ("POST", "/app/index.html"),
    ],
)
def test_the_rest_is_asked_of_the_other_pc(
    page: TestClient, other: Other, method: str, path: str
) -> None:
    answer = page.request(method, path)
    assert (answer.status_code, answer.text) == (201, "from far")
    assert [(m, p) for m, p, _, _ in other.asked] == [(method, path)]


def test_a_request_and_its_answer_pass_unchanged(
    page: TestClient, other: Other
) -> None:
    answer = page.post(
        "/api/message",
        json={"a": 1},
        headers={"Origin": "http://127.0.0.1:8778", "Host": "127.0.0.1:8778"},
    )
    ((_, _, body, headers),) = other.asked
    assert body == b'{"a":1}'
    assert headers["host"] == "127.0.0.1:8778"  # the other PC's guard reads it
    assert headers["origin"] == "http://127.0.0.1:8778"
    assert headers["content-type"] == "application/json"
    assert "connection" not in headers
    assert (answer.headers["etag"], answer.headers["x-kept"]) == ('"far"', "yes")
    assert "connection" not in answer.headers


def test_without_the_tunnel_the_page_still_opens(
    page: TestClient, other: Other
) -> None:
    other.gone = True
    assert page.get("/app/").text == "near page"
    refused = page.get("/api/state")
    assert refused.status_code == 502
    assert "ConnectError" in refused.text


class Run:
    """An rsync that goes on until told."""

    def __init__(self) -> None:
        self.status: int | None = None
        self.ended = 0

    def poll(self) -> int | None:
        return self.status

    def terminate(self) -> None:
        self.ended += 1

    def wait(self) -> int:
        return 0


def test_the_copy_is_asked_for_now_and_then_and_never_twice_at_once(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(peer_pages.Path, "home", lambda: tmp_path)
    lines: list[list[str]] = []
    run, now = Run(), [0.0]

    def popen(line: list[str]) -> Run:
        lines.append(line)
        return run

    monkeypatch.setattr(peer_pages.subprocess, "Popen", popen)
    copy = peer_pages.Copy("desktop", ["ssh", "-o", "A=b"], clock=lambda: now[0])
    copy.stop()  # nothing runs yet
    copy.tick()
    assert peer_pages.folder().is_dir()
    assert lines[0][-4:] == [
        "-e",
        "ssh -o A=b",
        "desktop:.local/lib/tutor-live/current/app/build/web/",
        f"{tmp_path}/.cache/tutor/peer-page/",
    ]
    now[0] = peer_pages.REFRESH_S
    copy.tick()  # the first one still goes on
    run.status = 0
    now[0] -= 1
    copy.tick()  # done, but not time yet
    assert len(lines) == 1
    now[0] += 1
    copy.tick()
    assert len(lines) == 2
    copy.stop()
    assert run.ended == 1


@pytest.fixture
def port() -> int:
    with socket.create_server(("127.0.0.1", 0)) as free:
        return int(free.getsockname()[1])


def test_it_answers_on_the_port_until_the_block_ends(port: int) -> None:
    app = PlainTextResponse("here")
    with peer_pages.served(app, port):
        asked = http.client.HTTPConnection("127.0.0.1", port, timeout=30)
        asked.request("GET", "/")
        answer = asked.getresponse()
        assert (answer.read(), answer.getheader("server")) == (b"here", None)
        asked.close()
        with pytest.raises(OSError, match="in use"), peer_pages.served(app, port):
            pytest.fail("two on one port")
    with pytest.raises(ConnectionRefusedError):
        socket.create_connection(("127.0.0.1", port), timeout=30)


def test_the_far_client_asks_through_the_socket(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(httpx.AsyncHTTPTransport, "handle_async_request", REAL_SEND)
    monkeypatch.chdir(tmp_path)  # a socket's whole path may have 107 letters

    async def answer(
        reader: asyncio.StreamReader, writer: asyncio.StreamWriter
    ) -> None:
        await reader.readuntil(b"\r\n\r\n")
        writer.write(b"HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\nhere")
        await writer.drain()
        writer.close()

    async def ask() -> str:
        link = Path("far.sock")
        async with (
            await asyncio.start_unix_server(answer, link),
            peer_pages.far_client(link) as far,
        ):
            return (await far.get("http://tutor/")).text

    assert asyncio.run(ask()) == "here"
