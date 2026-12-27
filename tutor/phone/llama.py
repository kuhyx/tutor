# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""claude-phone's small model: an OpenAI-style server at ``PHONE_MODEL_URL``.

The address holds a secret, so it is never logged. The first call may take a
minute (the model is loaded then); a refused connection means there is no
small model now.
"""

from __future__ import annotations

import json
import logging
import os
import time
from typing import Any, Final

import httpx

ENV: Final = "PHONE_MODEL_URL"
PROBE_S: Final = 2.0
LOADING_S: Final = 90.0  # how long a server that says "loading" is waited for
TIMEOUT_S: Final = 420.0  # 5000 characters read and ~300 tokens written, slowly
MAX_TOKENS: Final = 700
MAX_PROMPT: Final = 6500  # characters, ~1900 tokens
_LOADING: Final = 503
_logger = logging.getLogger(__name__)


def address() -> str:
    """The model's address, or ``""`` when claude-phone gave none."""
    return os.environ.get(ENV, "").rstrip("/")


def _health() -> int | None:
    """The HTTP status of ``/health``, ``None`` when nothing answers there."""
    if not address():
        return None
    try:
        return httpx.get(f"{address()}/health", timeout=PROBE_S).status_code
    except (httpx.HTTPError, OSError) as err:
        _logger.warning("the small model does not answer: %s", type(err).__name__)
        return None


def ready(wait: float = 0.0) -> bool:
    """Whether a model server answers; one still loading gets ``wait`` seconds.

    claude-phone does not promise ``/health``: any other status (404) still
    says that the server is there.
    """
    until = time.monotonic() + wait
    while (status := _health()) == _LOADING and time.monotonic() < until:
        time.sleep(1.0)
    return status is not None and (status != _LOADING or not wait)


def chat(
    system: str, messages: list[dict[str, str]], schema: dict[str, Any]
) -> dict[str, Any] | None:
    """The small model's answer in ``schema``, or ``None`` when it gives none."""
    size = len(system) + sum(len(m["content"]) for m in messages)
    if size > MAX_PROMPT:  # a card draft: it would take many minutes, and badly
        _logger.warning("%d characters are too many for the small model", size)
        return None
    if not ready(LOADING_S):
        return None
    form = {"name": "answer", "strict": True, "schema": schema}
    payload = {
        "model": "local",
        "messages": [{"role": "system", "content": system}, *messages],
        "response_format": {"type": "json_schema", "json_schema": form},
        "max_tokens": MAX_TOKENS,
        "temperature": 0.3,
        "chat_template_kwargs": {"enable_thinking": False},
    }
    try:
        reply = httpx.post(
            f"{address()}/v1/chat/completions", json=payload, timeout=TIMEOUT_S
        )
        reply.raise_for_status()
        raw = json.loads(reply.json()["choices"][0]["message"]["content"])
    except httpx.HTTPStatusError as err:  # its text would show the address
        _logger.warning("the small model failed: HTTP %d", err.response.status_code)
        return None
    except (httpx.HTTPError, OSError, ValueError, LookupError, TypeError) as err:
        _logger.warning("the small model failed: %s", type(err).__name__)
        return None
    return raw if isinstance(raw, dict) else None
