#!/usr/bin/env python3
# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Agent-E2E free-gateway stub: a model that gives no structured output.

``scripts/e2e_sandbox.sh restart --free-schema fail-once|fail-always`` points
the sandbox worker's free chat (``free_options.GATEWAY_ENV``) at it. A
``/v1/messages`` call answers with a ``StructuredOutput`` tool call whose
input breaks the turn schema (``BAD_INPUT``), so the Claude CLI exhausts its
StructuredOutput retries and ends the turn with
``error_max_structured_output_retries`` (board entries ``tutor:b84ee7b3ef`` /
``tutor:494a1fefa4``, ``tutor/free_schema.py``).

- ``fail-always``: every messages call answers the invalid tool call.
- ``fail-once``: until a request carries ``free_schema``'s corrective prompt;
  that one and every later call go to the real gateway (``--upstream``,
  OmniRoute), so the one re-ask gets a real answer.

Every other path (model lists, token counts) is proxied to the upstream.
Loopback only.
"""

from __future__ import annotations

import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import logging
import sys
from typing import Final
from urllib import error, request
import uuid

_logger = logging.getLogger(__name__)

# The start of tutor.free_schema.CORRECTIVE (no tutor import: a plain script).
MARK: Final = "[Your last reply was not valid structured output"
# A StructuredOutput input the turn schema refuses (no required field but a
# mistyped ``message``): the CLI re-asks, then gives up.
BAD_INPUT: Final = {"message": 5}
TOOL: Final = "StructuredOutput"
_HOP: Final = frozenset(
    {"host", "content-length", "connection", "transfer-encoding", "accept-encoding"}
)


def _tool_id() -> str:
    return "toolu_e2e" + uuid.uuid4().hex[:12]


def _sse(model: str) -> bytes:
    """One invalid ``StructuredOutput`` call in Anthropic's streaming format."""
    block = {"type": "tool_use", "id": _tool_id(), "name": TOOL, "input": {}}
    events = [
        (
            "message_start",
            {
                "type": "message_start",
                "message": {
                    "id": "msg_e2e_stub",
                    "type": "message",
                    "role": "assistant",
                    "model": model,
                    "content": [],
                    "stop_reason": None,
                    "stop_sequence": None,
                    "usage": {"input_tokens": 1, "output_tokens": 1},
                },
            },
        ),
        (
            "content_block_start",
            {
                "type": "content_block_start",
                "index": 0,
                "content_block": block,
            },
        ),
        (
            "content_block_delta",
            {
                "type": "content_block_delta",
                "index": 0,
                "delta": {
                    "type": "input_json_delta",
                    "partial_json": json.dumps(BAD_INPUT),
                },
            },
        ),
        ("content_block_stop", {"type": "content_block_stop", "index": 0}),
        (
            "message_delta",
            {
                "type": "message_delta",
                "delta": {"stop_reason": "tool_use", "stop_sequence": None},
                "usage": {"output_tokens": 12},
            },
        ),
        ("message_stop", {"type": "message_stop"}),
    ]
    return "".join(
        f"event: {name}\ndata: {json.dumps(body)}\n\n" for name, body in events
    ).encode()


def _plain(model: str) -> bytes:
    """The same call, non-streaming."""
    return json.dumps(
        {
            "id": "msg_e2e_stub",
            "type": "message",
            "role": "assistant",
            "model": model,
            "content": [
                {"type": "tool_use", "id": _tool_id(), "name": TOOL, "input": BAD_INPUT}
            ],
            "stop_reason": "tool_use",
            "stop_sequence": None,
            "usage": {"input_tokens": 1, "output_tokens": 12},
        }
    ).encode()


class _Stub(BaseHTTPRequestHandler):
    """An invalid tool call for a failing messages call; the upstream for the rest."""

    mode = "fail-always"
    upstream = "http://127.0.0.1:20128"
    healed = False  # fail-once: the corrective re-ask was seen

    def _body(self) -> bytes:
        return self.rfile.read(int(self.headers.get("Content-Length") or 0))

    def _send(self, status: int, ctype: str, data: bytes) -> None:
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _fails(self, body: bytes) -> bool:
        if not self.path.split("?")[0].endswith("/v1/messages"):
            return False
        if self.mode == "fail-always":
            return True
        if MARK.encode() in body or MARK in body.decode("utf-8", "replace"):
            type(self).healed = True
        return not type(self).healed

    def handle_any(self) -> None:
        """Answer one request."""
        body = self._body() if self.command in {"POST", "PUT"} else b""
        if self._fails(body):
            try:
                req = json.loads(body)
            except ValueError:
                _logger.warning("stub: request body is not JSON")
                req = {}
            model = str(req.get("model") or "free-best")
            sys.stderr.write(f"stub: invalid StructuredOutput for {self.path}\n")
            sys.stderr.flush()
            if req.get("stream"):
                self._send(200, "text/event-stream", _sse(model))
            else:
                self._send(200, "application/json", _plain(model))
            return
        self._proxy(body)

    def _proxy(self, body: bytes) -> None:
        headers = {k: v for k, v in self.headers.items() if k.lower() not in _HOP}
        req = request.Request(
            self.upstream + self.path,
            data=body or None,
            headers=headers,
            method=self.command,
        )
        try:
            with request.urlopen(req, timeout=600) as resp:  # the loopback upstream
                data, status = resp.read(), resp.status
                ctype = resp.headers.get("Content-Type", "application/json")
        except error.HTTPError as err:
            _logger.warning("stub: upstream answered %s", err.code)
            data, status = err.read(), err.code
            ctype = err.headers.get("Content-Type", "application/json")
        except OSError as err:
            _logger.warning("stub: upstream unreachable: %s", err)
            data, status, ctype = str(err).encode(), 502, "text/plain"
        self._send(status, ctype, data)

    def log_message(self, fmt: str, *args: object) -> None:
        """Quiet: one line per call is noise in the server log."""


for _verb in ("GET", "POST", "HEAD", "PUT"):
    setattr(_Stub, f"do_{_verb}", _Stub.handle_any)


def main() -> int:
    """Serve on 127.0.0.1:``--port`` until stopped."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--mode", choices=("fail-once", "fail-always"), required=True)
    parser.add_argument("--upstream", default="http://127.0.0.1:20128")
    args = parser.parse_args()
    _Stub.mode, _Stub.upstream = args.mode, args.upstream.rstrip("/")
    ThreadingHTTPServer(("127.0.0.1", args.port), _Stub).serve_forever()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
