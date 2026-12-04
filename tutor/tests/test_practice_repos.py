# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``practice.repos``: kuhy's repos, read-only, tracked text files only."""

from __future__ import annotations

import os
from pathlib import Path
import subprocess

import pytest

from tutor.practice import repos
from tutor.store import data_dir

_ENV = {
    "GIT_AUTHOR_NAME": "t",
    "GIT_AUTHOR_EMAIL": "t@t",
    "GIT_COMMITTER_NAME": "t",
    "GIT_COMMITTER_EMAIL": "t@t",
    "GIT_AUTHOR_DATE": "2026-11-30T10:00:00",
    "GIT_COMMITTER_DATE": "2026-11-30T10:00:00",
}


def git(repo: Path, *args: str) -> str:
    done = subprocess.run(
        [repos.GIT, "-C", str(repo), *args],
        capture_output=True,
        text=True,
        check=True,
        env={**os.environ, **_ENV},
    )
    return done.stdout.strip()


def make_repo(root: Path, name: str, files: dict[str, bytes]) -> Path:
    """A repo under ``root`` with ``files`` committed in one commit."""
    repo = root / name
    repo.mkdir(parents=True)
    git(repo, "init", "-q")
    for rel, body in files.items():
        (repo / rel).parent.mkdir(parents=True, exist_ok=True)
        (repo / rel).write_bytes(body)
    git(repo, "add", "-A")
    git(repo, "commit", "-q", "-m", "first")
    return repo


@pytest.fixture
def root(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    base = tmp_path / "src"
    base.mkdir()
    monkeypatch.setenv("TUTOR_PRACTICE_ROOT", str(base))
    make_repo(
        base,
        "app",
        {
            "README.md": b"# App\nIt does things.",
            "app.py": b"def f():\n    return 1\n",
            ".env": b"TOKEN=x",
            "keys/server.pem": b"-----",
            "logo.bin": b"\0\1\2",
        },
    )
    return base


def test_the_root_defaults_to_src_under_home(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("TUTOR_PRACTICE_ROOT", raising=False)
    assert repos.root() == Path.home() / "src"


def test_listing_keeps_only_named_repos_with_commits(root: Path) -> None:
    (root / "not-a-repo").mkdir()
    (root / ".hidden").mkdir()
    (root / ".hidden" / ".git").mkdir()
    empty = root / "empty"
    empty.mkdir()
    git(empty, "init", "-q")
    (root / "file.txt").write_text("x")
    assert repos.listing() == [repos.Repo("app", "2026-11-30")]


def test_listing_of_a_missing_root_is_empty(
    root: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("TUTOR_PRACTICE_ROOT", str(root / "gone"))
    assert repos.listing() == []


@pytest.mark.parametrize("name", ["missing", "../app", ".hidden", "a/b"])
def test_a_name_that_is_not_a_repo_is_refused(root: Path, name: str) -> None:
    with pytest.raises(repos.RepoError):
        repos.repo_dir(name)


def test_the_tutor_data_dir_is_never_a_repo(monkeypatch: pytest.MonkeyPatch) -> None:
    base = data_dir().parent
    monkeypatch.setenv("TUTOR_PRACTICE_ROOT", str(base.parent))
    (base / ".git").mkdir(parents=True, exist_ok=True)
    with pytest.raises(repos.RepoError, match="tutor's data"):
        repos.repo_dir(base.name)


def test_tracked_drops_denied_paths(root: Path) -> None:
    assert repos.tracked(root / "app") == ["README.md", "app.py", "logo.bin"]
    assert repos.denied("Config/.ENV.local")
    assert not repos.denied("src/env.py")


def test_read_file_reads_a_tracked_text_file(root: Path) -> None:
    assert repos.read_file("app", "app.py") == "def f():\n    return 1\n"


@pytest.mark.parametrize(
    ("rel", "why"),
    [(".env", "not a readable"), ("nope.py", "not a readable"), ("logo.bin", "binary")],
)
def test_read_file_refuses(root: Path, rel: str, why: str) -> None:
    with pytest.raises(repos.RepoError, match=why):
        repos.read_file("app", rel)


def test_a_tracked_path_that_is_no_longer_a_file_is_refused(root: Path) -> None:
    (root / "app" / "app.py").unlink()
    with pytest.raises(repos.RepoError, match="not a file"):
        repos.read_file("app", "app.py")


def test_a_failing_git_call_is_a_repo_error(root: Path) -> None:
    with pytest.raises(repos.RepoError, match="git show failed"):
        repos.read_commit("app", "deadbeef")


def test_cut_marks_a_long_text() -> None:
    assert repos.cut("abc", 5) == "abc"
    assert repos.cut("abcdef", 3) == "abc\n[... cut at 3 chars]"


def test_read_commit_shows_the_patch_without_denied_paths(root: Path) -> None:
    sha = git(root / "app", "rev-parse", "--short", "HEAD")
    shown = repos.read_commit("app", sha)
    assert "app.py" in shown
    assert "TOKEN" not in shown
    assert "-----" not in shown


def test_read_commit_refuses_a_non_hash(root: Path) -> None:
    with pytest.raises(repos.RepoError, match="not a commit"):
        repos.read_commit("app", "HEAD~1")


def test_snapshot_lists_commits_paths_and_readme(root: Path) -> None:
    snap = repos.snapshot("app")
    assert "first" in snap
    assert "app.py" in snap
    assert "It does things." in snap
    assert ".env" not in snap


def test_snapshot_without_readme_and_with_many_paths(
    root: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(repos, "MAX_PATHS", 1)
    make_repo(root, "bare", {"a.py": b"1", "b.py": b"2"})
    snap = repos.snapshot("bare")
    assert "(no README)" in snap
    assert "[... 1 more]" in snap
