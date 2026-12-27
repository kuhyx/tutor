# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""scripts/e2e_free_schema_stub.py: a free gateway with no structured output."""

from __future__ import annotations

from collections.abc import Iterator
from contextlib import contextmanager
import http.client
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import importlib.util
import json
from pathlib import Path
import threading
from typing import Any
import urllib.request

import pytest

from tutor import free_schema

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "e2e_free_schema_stub.py"


def _module() -> Any:
    spec = importlib.util.spec_from_file_location("e2e_free_schema_stub", SCRIPT)
    assert spec is not None
    assert spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class _Upstream(BaseHTTPRequestHandler):
    """The 'real gateway': answers every POST with a marker body."""

    def do_POST(self) -> None:
        self.rfile.read(int(self.headers.get("Content-Length") or 0))
        data = b'{"upstream": true}'
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, fmt: str, *args: object) -> None:
        """Quiet."""


@contextmanager
def _serve(handler: type[BaseHTTPRequestHandler]) -> Iterator[int]:
    server = ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        yield server.server_port
    finally:
        server.shutdown()
        server.server_close()


def _stub(mode: str, upstream: int) -> type[BaseHTTPRequestHandler]:
    stub = _module()

    class Stub(stub._Stub):
        """A fresh class per test: its own ``healed`` state."""

    Stub.mode, Stub.upstream, Stub.healed = mode, f"http://127.0.0.1:{upstream}", False
    return Stub


def _post(port: int, text: str, *, stream: bool = False) -> tuple[str, bytes]:
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    body = {
        "model": "free-best",
        "stream": stream,
        "messages": [{"role": "user", "content": [{"type": "text", "text": text}]}],
    }
    conn.request(
        "POST", "/v1/messages", json.dumps(body), {"Content-Type": "application/json"}
    )
    got = conn.getresponse()
    return got.getheader("Content-Type") or "", got.read()


def test_the_marker_is_the_start_of_the_corrective_prompt() -> None:
    assert free_schema.CORRECTIVE.startswith(_module().MARK)


def test_fail_once_answers_text_until_the_corrective_re_ask(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    # conftest blocks urlopen; the stub's upstream here is a loopback server.
    monkeypatch.setattr(urllib.request, "urlopen", urllib.request.build_opener().open)
    with _serve(_Upstream) as up, _serve(_stub("fail-once", up)) as port:
        ctype, data = _post(port, "hello", stream=True)
        assert ctype == "text/event-stream"
        assert b"input_json_delta" in data
        assert b'"name": "StructuredOutput"' in data
        _, plain = _post(port, "hello again")
        block = json.loads(plain)["content"][0]
        assert block["type"] == "tool_use"
        assert block["name"] == "StructuredOutput"
        assert block["input"] == {"message": 5}
        _, fixed = _post(port, free_schema.CORRECTIVE + "\n\nhello")
        assert json.loads(fixed) == {"upstream": True}
        _, later = _post(port, "the next turn")
        assert json.loads(later) == {"upstream": True}


def test_fail_always_never_reaches_the_upstream() -> None:
    with _serve(_Upstream) as up, _serve(_stub("fail-always", up)) as port:
        _, data = _post(port, free_schema.CORRECTIVE)
        assert json.loads(data)["stop_reason"] == "tool_use"
        assert "upstream" not in json.loads(data)
