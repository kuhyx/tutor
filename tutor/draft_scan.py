# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The reply's text while the model still writes it (display only).

A tutor turn comes back as the input of the ``StructuredOutput`` tool, which
the SDK streams as ``input_json_delta`` pieces of one JSON object.
:class:`Scanner` reads those pieces as they come and finds the top-level
keys. :meth:`Scanner.draft` is the ``message`` written so far, but only once
``images`` is known empty: a turn that asks for pictures may be rewritten
after the picture check, so its text is never shown early. The schema lists
``images`` before ``message`` (``models.TURN_SCHEMA``) so the model decides
that first.
"""

from __future__ import annotations

import json
import logging
import re
from typing import Final, Literal

_logger = logging.getLogger(__name__)
# A cut escape at the end of a partial string: its slashes, then ``u`` with
# up to 3 hex digits, or a high surrogate whose low half has not come yet.
_CUT: Final = re.compile(r"(\\+)(u[0-9a-fA-F]{0,3}|u[dD][89abAB][0-9a-fA-F]{2})?$")

type Pictures = Literal["unknown", "none", "some"]


def _whole(raw: str) -> str:
    """``raw`` (a partial JSON string body) with a cut escape dropped."""
    while True:  # ``\ud83d\`` cuts twice: the slash, then the high half
        found = _CUT.search(raw)
        # An even run of slashes is literal ``\\`` pairs: nothing is cut.
        if found is None or len(found.group(1)) % 2 == 0:
            return raw
        raw = raw[: found.end(1) - 1]


class Scanner:
    """Reads one ``StructuredOutput`` input as it streams."""

    def __init__(self) -> None:
        """Empty: nothing read yet."""
        self.buf = ""
        self.values: dict[str, int] = {}  # top-level key -> where its value starts
        self.message_end: int | None = None  # the closing quote of ``message``
        self._i = 0
        self._depth = 0
        self._in_str = False
        self._esc = False
        self._str_start = 0
        self._is_key = False
        self._expect_key = False
        self._key: str | None = None
        self._await_value = False

    def feed(self, piece: str) -> None:
        """Read one more piece of the JSON text."""
        self.buf += piece
        buf = self.buf
        while self._i < len(buf):
            c = buf[self._i]
            if self._in_str:
                self._string_char(c)
            else:
                self._char(c)
            self._i += 1

    def _string_char(self, c: str) -> None:
        if self._esc:
            self._esc = False
        elif c == "\\":
            self._esc = True
        elif c == '"':
            self._in_str = False
            if self._is_key:
                self._key = json.loads(self.buf[self._str_start : self._i + 1])
            elif self._str_start == self.values.get("message"):
                self.message_end = self._i

    def _char(self, c: str) -> None:
        if self._await_value and not c.isspace():
            if self._key is not None:
                self.values[self._key] = self._i
            self._await_value = False
        if c == '"':
            self._in_str, self._str_start = True, self._i
            self._is_key = self._depth == 1 and self._expect_key
            if self._is_key:
                self._expect_key = False
        elif c in "{[":
            self._depth += 1
            self._expect_key = c == "{" and self._depth == 1
        elif c in "}]":
            self._depth -= 1
        elif c == "," and self._depth == 1:
            self._expect_key = True
        elif c == ":" and self._depth == 1:
            self._await_value = True

    def pictures(self) -> Pictures:
        """Whether the turn asks for pictures, as far as read."""
        start = self.values.get("images")
        if start is None:
            return "unknown"
        rest = self.buf[start:].lstrip()
        if rest.startswith("null"):
            return "none"
        if not rest.startswith("["):
            return "unknown"
        inner = rest[1:].lstrip()
        if not inner:
            return "unknown"
        return "none" if inner.startswith("]") else "some"

    def draft(self) -> str:
        """``message`` so far; empty unless the turn is known to ask no picture."""
        start = self.values.get("message")
        if start is None or self.pictures() != "none" or self.buf[start] != '"':
            return ""
        end = self.message_end if self.message_end is not None else len(self.buf)
        raw = _whole(self.buf[start + 1 : end])
        try:
            text = json.loads(f'"{raw}"', strict=False)
        except ValueError as err:
            _logger.warning("draft text not readable yet: %s", err)
            return ""
        return text if isinstance(text, str) else ""
