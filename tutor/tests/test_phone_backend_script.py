# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``scripts/phone_backend.sh`` against a stand-in ``python3``."""

from __future__ import annotations

import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys

import pytest

SCRIPT = Path(__file__).parents[2] / "scripts" / "phone_backend.sh"
LEAK = "tok-never-printed"

# ``python3 -m venv DIR`` copies itself in as that venv's python.
FAKE = f"""#!{sys.executable}
import os, shutil, sys
args = sys.argv[1:]
if args[:2] == ["-m", "venv"]:
    os.makedirs(args[2] + "/bin")
    shutil.copy(__file__, args[2] + "/bin/python")
elif args[:2] == ["-m", "pip"]:
    with open(os.environ["CALLS"], "a") as out:
        out.write("pip\\n")
    sys.exit(int(os.environ.get("PIP_EXIT", "0")))
elif args[:1] == ["-c"]:
    exec(args[1])
elif os.environ.get("SERVER_DIES"):
    sys.exit(3)
else:
    from http.server import BaseHTTPRequestHandler, HTTPServer

    class Status(BaseHTTPRequestHandler):
        def do_GET(self):
            want = "Bearer " + os.environ["PHONE_BACKEND_TOKEN"]
            self.send_response(200 if self.headers["Authorization"] == want else 401)
            self.end_headers()

        def log_message(self, *a):
            pass

    server = HTTPServer(("127.0.0.1", int(args[-1])), Status)
    server.handle_request()
"""


@pytest.fixture
def repo(tmp_path: Path) -> Path:
    (tmp_path / "repo/scripts").mkdir(parents=True)
    (tmp_path / "repo/packages/code_runner").mkdir(parents=True)
    shutil.copy(SCRIPT, tmp_path / "repo/scripts")
    (tmp_path / "repo/pyproject.toml").write_text("one")
    (tmp_path / "repo/packages/code_runner/pyproject.toml").write_text("runner")
    (tmp_path / "bin").mkdir()
    (tmp_path / "bin/python3").write_text(FAKE)
    (tmp_path / "bin/python3").chmod(0o755)
    return tmp_path


def start(root: Path, **extra: str) -> subprocess.CompletedProcess[str]:
    with socket.socket() as free:
        free.bind(("127.0.0.1", 0))
        port = free.getsockname()[1]
    env = {
        "PATH": f"{root / 'bin'}:{os.environ['PATH']}",
        "HOME": str(root),
        "CALLS": str(root / "calls"),
        "PHONE_BACKEND_TOKEN": LEAK,
        "PHONE_BACKEND_PORT": str(port),
        **extra,
    }
    got = subprocess.run(
        [str(root / "repo/scripts/phone_backend.sh")],
        env=env,
        capture_output=True,
        text=True,
        timeout=60,
        check=False,
    )
    assert LEAK not in got.stdout + got.stderr
    return got


def installs(root: Path) -> int:
    return (root / "calls").read_text().count("pip")


def venvs(root: Path) -> list[str]:
    return sorted(p.name for p in (root / ".cache/phone-backend/tutor-venvs").iterdir())


def test_installs_once_per_dependency_hash(repo: Path) -> None:
    first = start(repo)
    assert first.returncode == 0, first.stdout + first.stderr
    assert first.stdout.splitlines()[-1] == "BACKEND_READY"
    assert installs(repo) == 2
    was = venvs(repo)
    again = start(repo, PIP_EXIT="1")  # offline: nothing to install
    assert again.stdout == "BACKEND_READY\n"
    assert installs(repo) == 2
    (repo / "repo/pyproject.toml").write_text("two")
    assert start(repo).returncode == 0
    assert installs(repo) == 4
    assert len(venvs(repo)) == 1
    assert venvs(repo) != was


def test_a_failed_install_starts_on_the_earlier_one(repo: Path) -> None:
    assert start(repo).returncode == 0
    was = venvs(repo)
    (repo / "repo/pyproject.toml").write_text("two")
    got = start(repo, PIP_EXIT="1")
    assert got.returncode == 0, got.stdout + got.stderr
    assert got.stdout.splitlines()[-1] == "BACKEND_READY"
    assert venvs(repo) == was


def test_a_first_install_that_fails_says_so(repo: Path) -> None:
    got = start(repo, PIP_EXIT="1")
    assert got.returncode == 1
    assert "BACKEND_READY" not in got.stdout
    assert venvs(repo) == []


def test_a_server_that_dies_is_not_ready(repo: Path) -> None:
    got = start(repo, SERVER_DIES="1")
    assert got.returncode == 1
    assert "BACKEND_READY" not in got.stdout
