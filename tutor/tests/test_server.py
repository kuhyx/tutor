# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The server: `/` redirect, state / start / message / stop, errors, media."""

from __future__ import annotations

from typing import TYPE_CHECKING, Any

from claude_agent_sdk import ProcessError
import pytest
from starlette.testclient import TestClient

from tutor import server, signed_state
from tutor.engine import Engine
from tutor.outage import ClaudeUnavailableError
from tutor.server import create_app
from tutor.store import Store
from tutor.tests._fakes import BASE_URL, FakeCredit, FakeSession, ManualClock, turn

if TYPE_CHECKING:
    from collections.abc import Iterator
    from pathlib import Path

    from tutor.delivery import Delivery

NAME = "0123456789abcdef"


class Rig:
    def __init__(self, root: Path, fake: FakeSession) -> None:
        self.fake = fake
        self.images = root / "img"
        self.svgs = root / "svg"
        self.images.mkdir()
        self.svgs.mkdir()
        self.engine = Engine(
            store=Store(root / "data"),
            now=ManualClock(),
            credit_fn=FakeCredit(),
            session_factory=lambda _prompt: fake,
        )


@pytest.fixture
def rig(tmp_path: Path) -> Rig:
    replies = [turn("Begin"), turn("Next"), turn("Third"), turn("Fourth")]
    return Rig(tmp_path, FakeSession(*replies))


@pytest.fixture
def client(rig: Rig) -> Iterator[TestClient]:
    with TestClient(
        create_app(rig.engine, media_dirs=(rig.images, rig.svgs)), base_url=BASE_URL
    ) as c:
        yield c
    assert rig.engine._session is None


def test_root_redirects_to_the_flutter_app(client: TestClient) -> None:
    response = client.get("/", follow_redirects=False)
    assert response.status_code == 307
    assert response.headers["location"] == "/app/"
    assert client.get("/static/app.js").status_code == 404


def test_state(client: TestClient) -> None:
    assert client.get("/api/state").json()["session_id"] == ""


def test_stop_ends_the_live_session(client: TestClient) -> None:
    started = client.post("/api/start", json={}).json()
    assert started["session_id"]
    assert client.post("/api/stop", json={}).json()["session_id"] == ""
    assert client.post("/api/stop", json={}).status_code == 200  # nothing live: a no-op


def test_start_then_message(client: TestClient, rig: Rig) -> None:
    card = rig.engine.deck[0].id
    started = client.post("/api/start", json={"card_id": card})
    assert started.status_code == 200
    assert started.json()["card"]["id"] == card
    reply = client.post("/api/message", json={"text": " hello ", "msg_id": "m1"})
    assert reply.status_code == 200
    texts = [m["text"] for m in reply.json()["messages"]]
    assert texts == ["Begin", "hello", "Next"]


def test_message_passes_a_numeric_sent_at_only(
    client: TestClient, rig: Rig, monkeypatch: pytest.MonkeyPatch
) -> None:
    seen: list[float | None] = []
    real = rig.engine.reply

    async def spy(
        text: str, advance: float, msg_id: str, via: Delivery
    ) -> dict[str, Any]:
        seen.append(via.sent_at)
        return await real(text, advance, msg_id, via)

    monkeypatch.setattr(rig.engine, "reply", spy)
    client.post("/api/start", json={})
    client.post("/api/message", json={"text": "a", "msg_id": "m1", "sent_at": 5})
    client.post("/api/message", json={"text": "b", "msg_id": "m2", "sent_at": "x"})
    assert seen == [5.0, None]


def test_leaving_the_app_closes_the_model_session(rig: Rig) -> None:
    with TestClient(
        create_app(rig.engine, media_dirs=(rig.images, rig.svgs)), base_url=BASE_URL
    ) as c:
        c.post("/api/start", json={})
        assert rig.fake.closed == 0
    assert rig.fake.closed == 1


def test_start_defaults_to_the_first_open_card(client: TestClient) -> None:
    assert client.post("/api/start", json={}).status_code == 200


def test_unknown_card_is_a_502_with_a_traceback(client: TestClient) -> None:
    response = client.post("/api/start", json={"card_id": "no-such-card"})
    assert response.status_code == 502
    body = response.json()
    assert body["type"] == "ValueError"
    assert "unknown card" in body["error"]
    assert "Traceback" in body["traceback"]


@pytest.mark.parametrize("raw", ["not json {", "[1, 2]", "7"])
def test_start_survives_a_bad_body(client: TestClient, raw: str) -> None:
    response = client.post(
        "/api/start", content=raw, headers={"content-type": "application/json"}
    )
    assert response.status_code == 200


def test_empty_message_is_a_400(client: TestClient) -> None:
    response = client.post("/api/message", json={"text": "  "})
    assert response.status_code == 400
    assert response.json() == {"error": "empty message"}
    bad = client.post(
        "/api/message", content="oops", headers={"content-type": "application/json"}
    )
    assert bad.status_code == 400


def test_message_before_start_is_a_502(client: TestClient) -> None:
    response = client.post("/api/message", json={"text": "hi"})
    assert response.status_code == 502
    assert response.json()["error"] == "no session started"


def test_resent_msg_id_is_answered_once(client: TestClient, rig: Rig) -> None:
    client.post("/api/start", json={})
    first = client.post("/api/message", json={"text": "hi", "msg_id": "m" * 100})
    again = client.post("/api/message", json={"text": "hi", "msg_id": "m" * 100})
    assert again.json()["messages"] == first.json()["messages"]
    assert len(rig.fake.prompts) == 2
    assert rig.engine._conv is not None
    assert rig.engine._conv.resumed.answered_id == "m" * 64


def test_the_other_pc_can_ask_for_the_signed_rows() -> None:
    """tutor/peer.py there reads this route; the rows have tests of their own."""
    assert signed_state.PATH in {getattr(r, "path", "") for r in create_app().routes}


def test_unexpected_error_is_a_500_with_the_error_body(rig: Rig) -> None:
    # No route maps a KeyError: the app-level handler answers, then Starlette
    # re-raises for uvicorn's log (hence raise_server_exceptions=False).
    app = create_app(rig.engine, media_dirs=(rig.images, rig.svgs))
    with TestClient(app, base_url=BASE_URL, raise_server_exceptions=False) as c:
        c.post("/api/start", json={})
        rig.fake.replies.insert(0, KeyError("boom"))
        response = c.post("/api/message", json={"text": "hi"})
    assert response.status_code == 500
    body = response.json()
    assert body["type"] == "KeyError"
    assert body["error"] == "'boom'"
    assert "KeyError: 'boom'" in body["traceback"]


def test_sdk_error_is_a_502(client: TestClient, rig: Rig) -> None:
    client.post("/api/start", json={})
    rig.fake.replies.insert(0, ProcessError("cli exited", exit_code=1))
    response = client.post("/api/message", json={"text": "hi"})
    assert response.status_code == 502
    assert response.json()["type"] == "ProcessError"


def test_outage_is_a_503_with_its_times(client: TestClient, rig: Rig) -> None:
    client.post("/api/start", json={})
    rig.fake.replies.insert(0, ClaudeUnavailableError("rate_limit", 1234))
    response = client.post("/api/message", json={"text": "hi"})
    assert response.status_code == 503
    body = response.json()
    assert body["code"] == "claude_unavailable"
    assert (body["reason"], body["resets_at"]) == ("rate_limit", 1234)
    assert body["type"] == "ClaudeUnavailableError"


def test_media_serves_images_and_diagrams(client: TestClient, rig: Rig) -> None:
    (rig.images / f"{NAME}.png").write_bytes(b"PNGDATA")
    (rig.svgs / f"{NAME}.svg").write_text("<svg/>", encoding="utf-8")
    assert client.get(f"/media/{NAME}.png").content == b"PNGDATA"
    assert client.get(f"/media/{NAME}.svg").text == "<svg/>"


@pytest.mark.parametrize("name", ["..%2Fsecret.png", "short.png", f"{NAME}.exe"])
def test_media_unsafe_name_is_404(client: TestClient, name: str) -> None:
    assert client.get(f"/media/{name}").status_code == 404


def test_media_missing_file_is_404(client: TestClient) -> None:
    assert client.get(f"/media/{NAME}.png").status_code == 404
    assert client.get(f"/media/{NAME}-1.svg").status_code == 404


def test_create_app_builds_its_own_engine(
    rig: Rig, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(server, "Engine", lambda: rig.engine)
    cache = tmp_path / "images"
    cache.mkdir()
    (cache / f"{NAME}.jpg").write_bytes(b"JPG")
    with TestClient(create_app(), base_url=BASE_URL) as c:
        assert c.get("/api/state").status_code == 200
        assert c.get(f"/media/{NAME}.jpg").content == b"JPG"
        assert rig.engine.deck
