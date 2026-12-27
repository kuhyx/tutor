# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Shared rig for phone mode: the guarded app on a sandbox and a scripted model."""

from __future__ import annotations

import json
import time
from types import SimpleNamespace
from typing import TYPE_CHECKING, Any

from starlette.testclient import TestClient

from tutor import outage
from tutor.phone import cli, llama
from tutor.tests._cur import card, make_ctx, subject

if TYPE_CHECKING:
    from collections.abc import Callable, Iterator
    from pathlib import Path

    import pytest

START_KEY = "t0ken-of-this-start"
MODEL = "http://127.0.0.1:9999/s3cret"
BEARER = {"Authorization": f"Bearer {START_KEY}"}
RIDS = [f"01M4RBCX52MMHCK7K73E6KV9{n:02d}" for n in range(40, 80)]
PHONE = "107cb1bf-a093-416a-b356-a995e13f73fe"
WAIT_S = 8.0


class SmallModel:
    """claude-phone's model server: scripted answers, every payload kept."""

    def __init__(self, monkeypatch: pytest.MonkeyPatch, *answers: Any) -> None:
        self.answers, self.payloads = list(answers), []
        self.status = 404  # no ``/health`` is promised
        monkeypatch.setenv(llama.ENV, MODEL)
        fake = SimpleNamespace(
            get=self.get,
            post=self.post,
            HTTPError=llama.httpx.HTTPError,
            HTTPStatusError=llama.httpx.HTTPStatusError,
        )
        monkeypatch.setattr(llama, "httpx", fake)

    def get(self, _url: str, **_kw: Any) -> Any:
        return SimpleNamespace(status_code=self.status)

    def post(self, url: str, *, json: Any, **_kw: Any) -> Any:
        assert url == f"{MODEL}/v1/chat/completions"
        self.payloads.append(json)
        return _answer(self.answers.pop(0))


def _answer(value: Any) -> Any:
    body = {"choices": [{"message": {"content": json.dumps(value)}}]}
    return SimpleNamespace(raise_for_status=lambda: None, json=lambda: body)


def says(message: str, question: str = "", **more: Any) -> dict[str, Any]:
    """One answer of the small model's form."""
    return {"message": message, "question": question, "is_check": False, **more}


class Phone:
    """A running phone server; requests go the way the app sends them."""

    def __init__(self, client: TestClient, relay: Any) -> None:
        self.client, self.relay = client, relay
        self._rids = iter(RIDS)

    def send(self, kind: str, body: dict[str, Any]) -> dict[str, Any]:
        """Run one request to its result."""
        rid = next(self._rids)
        req = {"kind": kind, "dev": PHONE, "created": int(time.time() * 1000)}
        reply = self.client.post(
            f"/api/relay/{rid}", json={**req, "body": body}, headers=BEARER
        )
        assert reply.status_code == 202, reply.text
        until = time.monotonic() + WAIT_S
        while (row := self.relay.w.done.get(rid)) is None:
            assert time.monotonic() < until, f"{kind} was not answered"
            time.sleep(0.01)
        return dict(row["result"])

    def settle(self) -> None:
        """Wait until the lane that wrote the last result is free again."""
        until = time.monotonic() + WAIT_S
        while not self.relay.inbox.idle():
            assert time.monotonic() < until, "a lane is still busy"
            time.sleep(0.01)

    def node(self, path: str) -> Any:
        """The app's view of the local tree."""
        return self.relay.w.rtdb.mirror.get(tuple(path.split("/")))

    def appears(self, path: str) -> Any:
        """The node at ``path`` once the publisher wrote it."""
        until = time.monotonic() + WAIT_S
        while (found := self.node(path)) is None:
            assert time.monotonic() < until, f"{path} was never written"
            time.sleep(0.01)
        return found


def serve(
    root: Path, *, prepare: Callable[[Any], None] | None = None
) -> Iterator[Phone]:
    """The server on ``root``'s one subject, "car" (``prepare``: more files)."""
    ctx, _ = make_ctx(root)
    if not (root / "subjects").exists():
        subject(ctx, found={"c1": card("a", 1), "c2": card("a", 2)})
    if prepare is not None:
        prepare(ctx)
    app, relay = cli.build(START_KEY, 8779)
    try:
        with TestClient(app, base_url="http://127.0.0.1:8779") as client:
            until = time.monotonic() + WAIT_S
            while not relay.ready.is_set():
                assert time.monotonic() < until, "the relay did not come up"
                time.sleep(0.01)
            yield Phone(client, relay)
    finally:
        outage.probe = None
