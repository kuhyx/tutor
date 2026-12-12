# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Pinned subjects: cards only from the web pages the learner named.

A goal containing ``https://`` URLs pins the subject to those pages: the
planner is shown them and every card is drafted from one of them, never from
a wiki search. The page text comes from ``ctx.text`` (``sources.page_text``:
fetched once, cached on disk), which is also what the excerpt check reads, so
the model drafts from and the check verifies against one text. The hosts the
learner typed are the allowlist; nothing else is fetched. A merged subject
pins each module to its own pages instead (``pinned.json``, :func:`module_pins`).
"""

from __future__ import annotations

from dataclasses import dataclass
import logging
import re
from typing import TYPE_CHECKING, Final
from urllib.parse import urlsplit

from tutor import codes
from tutor.curriculum import wiki
from tutor.curriculum.errors import BAD_REQUEST, RequestError
from tutor.curriculum.subject_store import read_json

if TYPE_CHECKING:
    from collections.abc import Callable
    from pathlib import Path

MAX_PINNED: Final = 20
PINS_FILE: Final = "pinned.json"  # module id -> its pinned URLs (``merge``)
# Essays run long (a Paul Graham essay is ~7000 words); a wiki extract's
# 2500-word clip would hide most of one, and at most 3 are sent per module.
MAX_WORDS: Final = 8000
MAX_TITLE: Final = 80
_URL: Final = re.compile(r"https://[^\s<>\"'()\[\]{}]+")
_TRAILING: Final = ".,;:!?"
_logger = logging.getLogger(__name__)


@dataclass(frozen=True)
class WebPage:
    """A pinned page: its URL, a title and the full cached text."""

    url: str
    title: str
    text: str


def pinned(goal: str) -> list[str]:
    """The ``https`` URLs in ``goal``, in order, each once, at most 20."""
    found = [m.group().rstrip(_TRAILING) for m in _URL.finditer(goal)]
    return list(dict.fromkeys(found))[:MAX_PINNED]


def module_pins(where: Path, module_id: str) -> tuple[str, ...]:
    """The pages ``pinned.json`` pins one module to (``()``: the goal's, if any).

    A merged subject (``merge``) keeps each module's own pages there: one
    goal cannot hold six subjects' URLs. PC only, never published.
    """
    raw = read_json(where / PINS_FILE, {})
    urls = raw.get(module_id) if isinstance(raw, dict) else None
    if not isinstance(urls, list):
        return ()
    return tuple(pinned(" ".join(u for u in urls if isinstance(u, str))))


def without_urls(goal: str) -> str:
    """``goal`` with its URLs removed (the words that name the subject)."""
    return _URL.sub(" ", goal)


def title(text: str, url: str) -> str:
    """The page's first line (its ``<title>``), else the URL's last part."""
    first = " ".join(text.strip().split("\n", 1)[0].split())
    if first:
        return first[:MAX_TITLE]
    parts = urlsplit(url)
    return parts.path.rstrip("/").rsplit("/", 1)[-1] or parts.netloc


def fetch(text: Callable[[str], str], urls: list[str]) -> list[WebPage]:
    """The pinned pages that have text; ``sources_missing`` only if none has.

    A dead link or a script-only page (a GitLab repo view) is skipped and
    logged: one such link must not fail a goal that names fifteen good pages.
    """
    pages: list[WebPage] = []
    skipped: list[str] = []
    for url in urls:
        try:
            body = text(url)
        except OSError as err:
            skipped.append(f"cannot fetch {url}: {err}")
            _logger.warning("pinned page skipped: %s", skipped[-1])
            continue
        if len(body) < wiki.MIN_CHARS:
            skipped.append(
                f"{url} has too little text to teach from ({len(body)} chars)"
            )
            _logger.warning("pinned page skipped: %s", skipped[-1])
            continue
        pages.append(WebPage(url, title(body, url), body))
    if skipped and not pages:
        msg = "; ".join(skipped)
        raise RequestError(BAD_REQUEST, msg, error_kind=codes.SOURCES_MISSING)
    return pages


def source(page: WebPage) -> wiki.Source:
    """The text the card drafter sees (clipped; the check reads it all)."""
    return wiki.Source(page.url, page.title, " ".join(page.text.split()[:MAX_WORDS]))


def listing(pages: list[WebPage], lead: int = 120) -> str:
    """The planner's view of the pinned pages: title, URL, first words."""
    shown = "\n\n".join(
        f'<page title="{p.title}" url="{p.url}">\n'
        f"{' '.join(p.text.split()[:lead])}\n</page>"
        for p in pages
    )
    return (
        "This subject is PINNED: every card is written ONLY from the pages "
        "below, not from Wikipedia or Wikibooks. Plan modules these pages "
        "cover well, each drawing on one or more of them; a module `title` "
        "names the idea plainly.\n\n" + shown
    )
