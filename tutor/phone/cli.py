# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``python -m tutor phone --port N``: the tutor on the phone (loopback only)."""

from __future__ import annotations

import argparse
import asyncio
import contextlib
import logging
import os
import sys
import time
from typing import TYPE_CHECKING, Final

import uvicorn

from tutor import outage, resume
from tutor.engine import Engine
from tutor.phone import llama, reach, routes, session, stamp
from tutor.phone.guard import TokenGuard
from tutor.phone.local_only import LocalOnly
from tutor.phone.relay import PhoneRelay, handed_over
from tutor.phone.sync import PhoneSync
from tutor.relay import local_send, local_stream, phases
from tutor.relay.worker import running
from tutor.server import create_app

if TYPE_CHECKING:
    from collections.abc import AsyncIterator

    from starlette.applications import Starlette

BEARER_ENV: Final = "PHONE_BACKEND_TOKEN"
PORT_ENV: Final = "PHONE_BACKEND_PORT"
NO_KEY: Final = "/nonexistent/tutor-phone-has-no-ledger-key"
_API: Final = ("ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL")


def take_env() -> str:
    """The start's token; the environment made safe for child processes."""
    token = os.environ.pop(BEARER_ENV, "")
    for name in _API:  # his subscription, never an API key
        os.environ.pop(name, None)
    os.environ["TUTOR_KEY"] = NO_KEY  # the phone signs no credit
    if not llama.address():  # never look for an Ollama here
        os.environ["TUTOR_LOCAL_MODEL_URL"] = "http://127.0.0.1:9"
    return token


def build(token: str, port: int) -> tuple[TokenGuard, PhoneRelay]:
    """The guarded app and its relay, on the data dir's files."""
    # Its INFO lines hold the database URL, token included.
    for name in ("httpx", "httpcore"):
        logging.getLogger(name).setLevel(logging.WARNING)
    probe = reach.Reach()
    outage.probe = probe.check
    sink = phases.PhaseSink()
    made = session.session_factory(sink, lambda: engine.card)
    engine = Engine(session_factory=made)
    engine.store.stamp = stamp.stamper()
    last = resume.latest_today(engine.store.root / "sessions", time.strftime("%Y%m%d"))
    if last is not None and not handed_over(last):
        engine.resume_latest()
    db = LocalOnly()
    relay = PhoneRelay(engine, db, sink, time.time)
    app = create_app(engine, port=port)
    sync = PhoneSync(relay)
    app.router.routes[0:0] = [
        local_send.route(relay),
        local_stream.route(relay, db),
        *routes.Routes(relay, sync, probe).routes(),
    ]
    inner = app.router.lifespan_context

    @contextlib.asynccontextmanager
    async def lifespan(host: Starlette) -> AsyncIterator[None]:
        async with inner(host), running(relay):
            rounds = asyncio.create_task(sync.run())
            try:
                yield
            finally:
                rounds.cancel()
                with contextlib.suppress(asyncio.CancelledError):
                    await rounds

    app.router.lifespan_context = lifespan
    return TokenGuard(app, token), relay


def main(argv: list[str]) -> int:
    """Serve until stopped; refuse to start without a token."""
    parser = argparse.ArgumentParser(prog="python -m tutor phone")
    parser.add_argument("--port", type=int, default=int(os.environ.get(PORT_ENV) or 0))
    port = parser.parse_args(argv).port
    logging.basicConfig(level=logging.WARNING)
    token = take_env()
    if not token or not port:
        sys.stderr.write(f"tutor phone: {BEARER_ENV} and a port are needed\n")
        return 1
    app, _relay = build(token, port)
    uvicorn.run(app, host="127.0.0.1", port=port, log_level="warning")
    return 0
