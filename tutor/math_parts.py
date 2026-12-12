# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
r"""Card text split into words and LaTeX math, as the app draws it.

A port of ``mathParts`` in ``app/lib/util/math_parts.dart``; both pass the
math rows of ``contract/card_fit.json``. ``$...$`` is inline math,
``$$...$$`` math on its own line. A single ``$`` opens math only when a
non-space follows it and closes it only after a non-space, with no digit
right after (pandoc's rule), so "costs $5 or $10" stays words; ``\$`` is a
plain dollar.

:func:`shown` is how wide inline math draws, in characters, for the phone
page estimate (``card_fit``): every command one character, except those
that only set a style or a layout, which draw nothing of their own.
"""

from __future__ import annotations

import re
from typing import Final, NamedTuple


class Part(NamedTuple):
    """One run of card text: words, or TeX to draw."""

    text: str  # the words, or the TeX source without its dollars
    tex: bool = False
    display: bool = False  # ``$$...$$``: its own line


_SPACE: Final = re.compile(r"\s")
_DIGIT: Final = re.compile(r"[0-9]")  # Dart's \d: ASCII digits only


def _closing(text: str, start: int) -> int | None:
    """Where the inline math opened just before ``start`` closes, or None."""
    if start >= len(text) or _SPACE.match(text[start]):
        return None
    j = start
    while j < len(text):
        if text[j] == "\\":
            j += 2  # an escaped character (``\\$``, ``\\\\``) is TeX, never the end
            continue
        if text[j] == "$" and j != start:
            spaced = bool(_SPACE.match(text[j - 1]))
            digit = j + 1 < len(text) and bool(_DIGIT.match(text[j + 1]))
            if not spaced and not digit:
                return j
        j += 1
    return None


def parts(text: str) -> list[Part]:
    """``text`` split into words and math, in order (empty runs left out)."""
    found: list[Part] = []
    words: list[str] = []

    def flush() -> None:
        if words:
            found.append(Part("".join(words)))
        words.clear()

    i = 0
    while i < len(text):
        if text.startswith("\\$", i):
            words.append("$")
            i += 2
            continue
        if text.startswith("$$", i):
            end = text.find("$$", i + 2)
            tex = "" if end < 0 else text[i + 2 : end].strip()
            if tex:
                flush()
                found.append(Part(tex, tex=True, display=True))
                i = end + 2
                continue
        elif text[i] == "$":
            close = _closing(text, i + 1)
            if close is not None:
                flush()
                found.append(Part(text[i + 1 : close], tex=True))
                i = close + 1
                continue
        words.append(text[i])
        i += 1
    flush()
    return found


# Commands that only set a style, a size or a layout: they draw nothing of
# their own (their argument still counts).
SILENT: Final = frozenset(
    {
        "left", "right", "big", "Big", "bigg", "Bigg", "bigl", "bigr",
        "Bigl", "Bigr", "middle", "mathbf", "mathrm", "mathit", "mathbb",
        "mathcal", "mathsf", "mathtt", "mathfrak", "boldsymbol", "text",
        "textbf", "textit", "textrm", "operatorname", "frac", "dfrac",
        "tfrac", "displaystyle", "textstyle", "limits", "nolimits", "hat",
        "bar", "vec", "tilde", "dot", "ddot", "overline", "underline",
        "widehat", "widetilde", "mathop", "mathbin", "mathrel",
    }
)  # fmt: skip
_COMMAND: Final = re.compile(r"\\([A-Za-z]+|.)", re.DOTALL)
_SPACING: Final = frozenset(",;:! ")  # \, \; \: \! and "\ ": thin spaces
_DROPPED: Final = re.compile(r"[{}^_&\s]")


def shown(tex: str) -> str:
    r"""Inline ``tex`` as the characters it takes on a line (at least one).

    A command is one character (``\alpha``, ``\cdot``, ``\{``), a style
    or layout command (:data:`SILENT`) or a thin space none; braces,
    ``^``, ``_``, ``&`` and spaces none. So ``\frac{a}{b}`` counts as
    ``ab``, wider than it draws: the estimate errs tall.
    """

    def one(match: re.Match[str]) -> str:
        name = match.group(1)
        return "" if name in SILENT or name in _SPACING else "x"

    return _DROPPED.sub("", _COMMAND.sub(one, tex)) or "x"
