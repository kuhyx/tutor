# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A release ships committed code only, never someone's uncommitted work.

2026-12-07: ``~/src/tutor`` held another change in progress (media/crop),
and ``deploy.sh`` copied the working tree, so a deploy from there would have
put it live. ``deploy.sh`` now builds from a clean detached worktree of HEAD,
and ``tutor_deploy.sh`` refuses (``check_release_src.sh``) to copy a release
from a tree with uncommitted work unless told ``--allow-dirty``.
"""

from __future__ import annotations

from pathlib import Path
import subprocess

SCRIPTS = Path(__file__).resolve().parents[2] / "scripts"
CHECK = SCRIPTS / "check_release_src.sh"


def _git(repo: Path, *args: str) -> None:
    subprocess.run(["git", "-C", str(repo), *args], check=True, capture_output=True)


def _repo(tmp_path: Path) -> Path:
    """A git checkout with one committed file and an ignored dir."""
    repo = tmp_path / "repo"
    repo.mkdir()
    _git(repo, "init", "-q")
    (repo / "a.py").write_text("x = 1\n", encoding="utf-8")
    (repo / ".gitignore").write_text("build/\n", encoding="utf-8")
    _git(repo, "add", "-A")
    _git(
        repo,
        "-c",
        "user.name=t",
        "-c",
        "user.email=t@t",
        "-c",
        "commit.gpgsign=false",
        "commit",
        "-qm",
        "init",
        "--no-verify",
    )
    return repo


def _check(src: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [str(CHECK), str(src)], capture_output=True, text=True, check=False
    )


def test_a_clean_checkout_passes(tmp_path: Path) -> None:
    repo = _repo(tmp_path)
    (repo / "build").mkdir()
    (repo / "build/out.js").write_text("ignored\n", encoding="utf-8")
    assert _check(repo).returncode == 0


def test_an_edited_tracked_file_is_refused_and_named(tmp_path: Path) -> None:
    repo = _repo(tmp_path)
    (repo / "a.py").write_text("x = 2\n", encoding="utf-8")
    done = _check(repo)
    assert done.returncode == 1
    assert "a.py" in done.stderr
    assert "deploy.sh" in done.stderr


def test_a_new_untracked_file_is_refused(tmp_path: Path) -> None:
    """The crop work's new ``tutor/crop.py`` would have shipped too."""
    repo = _repo(tmp_path)
    (repo / "sub").mkdir()
    (repo / "sub/crop.py").write_text("y = 1\n", encoding="utf-8")
    done = _check(repo)
    assert done.returncode == 1
    assert "sub/crop.py" in done.stderr


def test_a_tree_outside_git_passes(tmp_path: Path) -> None:
    """A plain dir has nothing to compare with; the copy is all there is."""
    assert _check(tmp_path).returncode == 0


def test_the_deploy_path_ships_a_clean_snapshot_of_head() -> None:
    """The guard is only worth its tests if the deploy path calls it."""
    deploy = (SCRIPTS / "deploy.sh").read_text(encoding="utf-8")
    tutor_deploy = (SCRIPTS / "tutor_deploy.sh").read_text(encoding="utf-8")
    assert "worktree add --quiet --detach" in deploy
    assert deploy.index("make_snapshot\n") < deploy.index("flutter build")
    assert '"$SNAP/scripts/tutor_deploy.sh"' in deploy
    release = tutor_deploy.split("copy_release() {", 1)[1].split("\n}\n", 1)[0]
    assert "check_release_src.sh" in release
    assert release.index("check_release_src.sh") < release.index("rsync")
    assert "--allow-dirty) ALLOW_DIRTY=1" in tutor_deploy
