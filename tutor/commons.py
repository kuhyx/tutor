# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The Wikimedia Commons side of image lookup: the guarded GET and the search.

Nothing but https on a Commons host is ever fetched. The caches and the credit
the UI shows live in :mod:`tutor.images`.
"""

from __future__ import annotations

import html
import json
import re
import time
from typing import Any, Final
import urllib.parse
import urllib.request

from tutor.curriculum.ids import tokenize

API: Final = "https://commons.wikimedia.org/w/api.php"
USER_AGENT: Final = "tutor/0.1 (https://github.com/kuhyx/tutor; local study tool)"
MIMES: Final = ("image/jpeg", "image/png", "image/svg+xml", "image/webp")
_TAG: Final = re.compile(r"<[^>]+>")
TIMEOUT: Final = 20
# Seconds before each new try of a search Commons was too busy for.
BUSY_WAITS: tuple[float, ...] = (0.5, 1.0, 2.0)
# The API host and both thumbnail hosts; a thumburl from the JSON is untrusted.
_HOSTS: Final = frozenset(f"{h}.wikimedia.org" for h in ("commons", "upload", "thumb"))
# Words that say nothing about which picture is meant; every other word counts,
# however short ("I/O", "mA", "4-20" are the point of some searches).
_STOP: Final = frozenset(
    {"a", "an", "and", "of", "the", "in", "on", "for", "to", "with"}
)
_SLASHED: Final = re.compile(r"\b([a-z])/([a-z])\b", re.IGNORECASE)
_PLURAL_MIN: Final = 4  # "ms" and "mas" are not plurals


def get(url: str) -> bytes:
    """GET a Commons URL; anything but https on a Commons host raises ValueError.

    Rebuilt on a literal ``https://``: no ``file:`` or custom scheme reaches urlopen.
    """
    parts = urllib.parse.urlsplit(url)
    if parts.scheme != "https" or parts.hostname not in _HOSTS:
        msg = f"not an https Commons URL: {url!r}"
        raise ValueError(msg)
    query = f"?{parts.query}" if parts.query else ""
    with urllib.request.urlopen(
        urllib.request.Request(
            f"https://{parts.netloc}{parts.path}{query}",
            headers={"User-Agent": USER_AGENT},
        ),
        timeout=TIMEOUT,
    ) as resp:
        data: bytes = resp.read()
    return data


def plain(value: str) -> str:
    """Strip HTML from a Commons metadata field."""
    return html.unescape(_TAG.sub("", value)).strip()


def meta(info: dict[str, Any], key: str) -> str:
    """One extmetadata field of an imageinfo block, as plain text."""
    return plain(str(info.get("extmetadata", {}).get(key, {}).get("value", "")))


def _squash(text: str) -> str:
    """Fold "I/O" to "IO": Commons titles and search treat the slash as a break."""
    return _SLASHED.sub(r"\1\2", text)


def tokens(text: str) -> set[str]:
    """Lowercase words (plural 's' folded away from words of 4+ letters)."""
    return {
        w.removesuffix("s") if len(w) >= _PLURAL_MIN else w
        for w in tokenize(_squash(text))
        if w not in _STOP
    }


def _context(page: dict[str, Any]) -> set[str]:
    """Words of the file's description and categories (the title is separate)."""
    info = (page.get("imageinfo") or [{}])[0]
    return tokens(" ".join(meta(info, k) for k in ("ImageDescription", "Categories")))


def _rank(term: str, page: dict[str, Any]) -> tuple[int, int, int] | None:
    """Sort key for a page, or None when a query word is nowhere on it.

    Every query word must appear whole. A page with all of them in its title
    beats one that only has them in its description or categories; then more
    title words, then Commons order.
    """
    query = tokens(term)
    if not query:
        return None
    title = tokens(page["title"])
    hits = len(query & title)
    if hits < len(query) and not query <= title | _context(page):
        return None
    return (int(hits < len(query)), -hits, page.get("index", 99))


class SearchError(OSError):
    """Commons did not answer the search: nothing is known about the term."""


def _ask(search: str) -> list[dict[str, Any]]:
    """Image pages for one Commons ``search``; :class:`SearchError` if refused.

    Commons refuses with HTTP 200 and an ``error`` object, most often
    ``cirrussearch-too-busy-error``, which hits at random: a later try is
    answered. Read as "no pages" it hid most pictures (2026-12-14 to 12-29).
    """
    query = urllib.parse.urlencode(
        {
            "action": "query",
            "format": "json",
            "generator": "search",
            "gsrsearch": f"{search} filetype:bitmap|drawing",
            "gsrnamespace": "6",
            "gsrlimit": "8",
            "prop": "imageinfo",
            "iiprop": "url|mime|extmetadata",
            "iiurlwidth": "800",
        }
    )
    code = ""
    for wait in (*BUSY_WAITS, None):
        data = json.loads(get(f"{API}?{query}"))
        if "error" not in data:
            return list(data.get("query", {}).get("pages", {}).values())
        code = str(data["error"].get("code", "unknown error"))
        if wait is None or "busy" not in code:
            break
        time.sleep(wait)
    msg = f"Commons search refused: {code}"
    raise SearchError(msg)


def _query(term: str) -> list[dict[str, Any]]:
    """Image pages Commons returns for ``term`` (all words must match).

    Asked by title first: Commons answers that even when its full-text search
    is too busy, and a title match is the one :func:`search` wants.
    """
    words = [w for w in term.replace('"', " ").split() if w.lower() not in _STOP]
    titled = _ask(" ".join(f"intitle:{w}" for w in words)) if words else []
    return titled or _ask(term)


def _usable(page: dict[str, Any]) -> dict[str, Any] | None:
    """The page as ``{"title", "info"}`` if it has a picture we can show."""
    info = (page.get("imageinfo") or [{}])[0]
    if info.get("mime") in MIMES and info.get("thumburl"):
        return {"title": page["title"], "info": info}
    return None


def search(term: str) -> dict[str, Any] | None:
    """Best image page for ``term``, or None.

    Commons search needs every word to match, so a long term is shortened one
    word at a time (down to two) until something comes back. A page only
    counts if every query word appears whole in its title, description or
    categories; otherwise a stemmed near-miss ("electromagnetic radiations"
    for "electromagnet") would be shown as if it were right. A page with all
    the words in its title ends the search; one that has some only in its
    description is kept as a fallback while shorter queries are tried. A wrong
    match that survives this is caught by the vision check.
    """
    words = _squash(term).split()
    fallback: dict[str, Any] | None = None
    for count in range(len(words), max(1, min(2, len(words))) - 1, -1):
        short = " ".join(words[:count])
        try:
            pages = _query(short)
        except SearchError:
            if fallback is None:
                raise
            break
        ranked = sorted(
            (key, index, page)
            for index, page in enumerate(pages)
            if (key := _rank(short, page)) is not None
        )
        for key, _index, page in ranked:
            if (found := _usable(page)) is None:
                continue
            if key[0] == 0:
                return found
            fallback = fallback or found
    return fallback
