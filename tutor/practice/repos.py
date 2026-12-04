# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""kuhy's git repos, read-only, as text for an ``own_code`` practice task.

A repo is a direct child of :func:`root` with a ``.git``; only its tracked
files are ever read, never one :data:`DENY` matches (secrets, keys, the
Firebase config), never a binary, and every text is cut at :data:`MAX_CHARS`.
The tutor's data dir is never a repo. Nothing here writes anywhere.
"""

from __future__ import annotations

from dataclasses import dataclass
import fnmatch
import logging
import os
from pathlib import Path
import re
import shutil
import subprocess
from typing import Final

from tutor.store import data_dir

MAX_CHARS: Final = 12000
MAX_PATHS: Final = 300
MAX_REPOS: Final = 30
README_CHARS: Final = 1500
LOG_COMMITS: Final = 15
DENY: Final = (
    ".env*",
    "*secret*",
    "*credential*",
    "*.pem",
    "*.key",
    "id_rsa*",
    "*firebase_local*",
    "*.lcov",
)
_logger = logging.getLogger(__name__)
_NAME: Final = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*", re.ASCII)
_COMMIT: Final = re.compile(r"[0-9a-f]{7,40}", re.ASCII)
_GIT_TIMEOUT: Final = 20
GIT: Final = shutil.which("git") or "/usr/bin/git"
_SHOW: Final = ("--stat", "--patch", "--no-color", "--no-ext-diff", "--no-textconv")


class RepoError(ValueError):
    """A repo, path or commit the reader refuses (the handler's bad_request)."""


@dataclass(frozen=True)
class Repo:
    """A repo's name and the day of its newest commit (``YYYY-MM-DD``)."""

    name: str
    last: str


def root() -> Path:
    """``$TUTOR_PRACTICE_ROOT``, else ``~/src``."""
    return Path(os.environ.get("TUTOR_PRACTICE_ROOT") or Path.home() / "src")


def _git(repo: Path, *args: str) -> str:
    done = subprocess.run(
        [GIT, "-c", "core.fsmonitor=false", "-C", str(repo), *args],
        capture_output=True,
        check=False,
        timeout=_GIT_TIMEOUT,
    )
    if done.returncode:
        msg = f"git {args[0]} failed in {repo.name}"
        raise RepoError(msg)
    return done.stdout.decode("utf-8", errors="replace")


def repo_dir(name: str) -> Path:
    """The repo called ``name`` under :func:`root`, or :class:`RepoError`."""
    base = root().resolve()
    path = (base / name).resolve() if _NAME.fullmatch(name) else None
    if path is None or path.parent != base or not (path / ".git").exists():
        msg = f"no repo {name!r}"
        raise RepoError(msg)
    tutor_data = data_dir().resolve()
    if tutor_data == path or tutor_data.is_relative_to(path):
        msg = f"{name} holds the tutor's data"
        raise RepoError(msg)
    return path


def listing() -> list[Repo]:
    """Every repo under :func:`root`, newest commit first, at most 30."""
    found: list[Repo] = []
    base = root()
    children = sorted(base.iterdir()) if base.is_dir() else []
    for child in children:
        if not (child / ".git").exists():
            continue
        try:
            path = repo_dir(child.name)
            last = _git(path, "log", "-1", "--format=%cs").strip()
        except (RepoError, OSError, subprocess.SubprocessError) as err:
            _logger.warning("practice repo %s left out: %s", child.name, err)
            continue
        if last:
            found.append(Repo(child.name, last))
    found.sort(key=lambda r: (r.last, r.name), reverse=True)
    return found[:MAX_REPOS]


def denied(path: str) -> bool:
    """A path whose name or any part matches :data:`DENY`."""
    parts = path.lower().split("/")
    return any(fnmatch.fnmatch(p, pat) for p in parts for pat in DENY)


def tracked(path: Path) -> list[str]:
    """The repo's tracked paths, denied ones dropped, sorted."""
    names = _git(path, "ls-files", "-z").split("\0")
    return sorted(n for n in names if n and not denied(n))


def cut(text: str, most: int = MAX_CHARS) -> str:
    """``text``, cut at ``most`` chars with a marker saying so."""
    return text if len(text) <= most else f"{text[:most]}\n[... cut at {most} chars]"


def read_file(name: str, rel: str) -> str:
    """A tracked text file of repo ``name``, cut; :class:`RepoError` else."""
    path = repo_dir(name)
    if rel not in tracked(path):
        msg = f"{rel!r} is not a readable tracked file of {name}"
        raise RepoError(msg)
    target = (path / rel).resolve()
    if not target.is_relative_to(path) or not target.is_file():
        msg = f"{rel!r} is not a file inside {name}"
        raise RepoError(msg)
    data = target.read_bytes()
    if b"\0" in data[:4096]:
        msg = f"{rel!r} is binary"
        raise RepoError(msg)
    return cut(data.decode("utf-8", errors="replace"))


def read_commit(name: str, commit: str) -> str:
    """``git show --stat --patch`` of ``commit``, denied paths left out, cut."""
    path = repo_dir(name)
    if not _COMMIT.fullmatch(commit):
        msg = f"{commit!r} is not a commit hash"
        raise RepoError(msg)
    excluded = [f":(exclude,glob,icase)**/{pat}" for pat in DENY]
    shown = _git(path, "show", *_SHOW, commit, "--", ".", *excluded)
    return cut(shown)


def snapshot(name: str) -> str:
    """What the task writer sees of a repo: commits, tracked paths, README."""
    path = repo_dir(name)
    log = _git(path, "log", f"-{LOG_COMMITS}", "--format=%h %cs %s").strip()
    paths = tracked(path)
    shown = "\n".join(paths[:MAX_PATHS])
    more = f"\n[... {len(paths) - MAX_PATHS} more]" if len(paths) > MAX_PATHS else ""
    readme = next((p for p in paths if p.lower() in {"readme.md", "readme"}), None)
    head = read_file(name, readme)[:README_CHARS] if readme else "(no README)"
    return (
        f"Repo {name}\n\nNewest commits:\n{log}\n\nTracked files:\n{shown}{more}"
        f"\n\nREADME (start):\n{head}"
    )
