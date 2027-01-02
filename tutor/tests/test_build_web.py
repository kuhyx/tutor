# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A deploy compiles the web app only when an input of it changed.

``deploy.sh`` builds in a new folder each time, so every deploy compiled the
whole app again, 35 s on a quiet PC and 62-70 s on a full one (2026-12-24), also
when only the server had changed. ``build_web.sh`` keeps a finished build under a
hash of its inputs.
"""

from __future__ import annotations

import os
from pathlib import Path
import subprocess

import pytest

SCRIPTS = Path(__file__).resolve().parents[2] / "scripts"
# Stands in for Flutter: logs its call, ends with the codes in `codes` first.
FVM = """#!/bin/bash
echo "$*" >> "$FAKE/calls"
rc="$(head -n1 "$FAKE/codes" 2>/dev/null)"
sed -i 1d "$FAKE/codes" 2>/dev/null
[[ "${rc:-0}" == 0 ]] || exit "$rc"
mkdir -p build/web/assets
cat lib/main.dart > build/web/main.dart.js
echo font > build/web/assets/font
"""


class Deploys:
    """Deploys of one repo: each builds in a new folder, all share the cache."""

    def __init__(self, tmp: Path) -> None:
        self.tmp = tmp
        self.count = 0
        self.cache = tmp / "cache"
        (tmp / "bin").mkdir()
        fvm = tmp / "bin/fvm"
        fvm.write_text(FVM, encoding="utf-8")
        fvm.chmod(0o755)

    def codes(self, *codes: int) -> None:
        text = "".join(f"{c}\n" for c in codes)
        (self.tmp / "codes").write_text(text, encoding="utf-8")

    def compiles(self) -> int:
        calls = self.tmp / "calls"
        return len(calls.read_text().splitlines()) if calls.exists() else 0

    def run(self, **changed: str) -> tuple[int, Path]:
        """Build a new snapshot; ``changed`` replaces the text of an input."""
        self.count += 1
        app = self.tmp / f"snap-{self.count}/app"
        texts = {
            "lib/main.dart": changed.get("main", "main"),
            "lib/config/firebase_local.dart": changed.get("firebase", "key"),
            "lib/l10n/gen/app_localizations.dart": changed.get("gen", "gen"),
            "../packages/tutor_core/lib/a.dart": changed.get("core", "core"),
            "web/index.html": "page",
            "assets/icon": "icon",
            "test/a_test.dart": changed.get("test", "test"),
            "pubspec.yaml": "name: tutor",
            "pubspec.lock": changed.get("lock", "lock"),
            "l10n.yaml": "arb-dir: lib/l10n",
            ".fvmrc": changed.get("flutter", "3.50.4"),
        }
        for name, text in texts.items():
            path = app / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text, encoding="utf-8")
        env = {
            **os.environ,
            "PATH": f"{self.tmp / 'bin'}:{os.environ['PATH']}",
            "FAKE": str(self.tmp),
            "TUTOR_WEB_CACHE": str(self.cache),
        }
        done = subprocess.run(
            [str(SCRIPTS / "build_web.sh"), str(app)],
            env=env, capture_output=True, text=True, timeout=30, check=False,
        )  # fmt: skip
        return done.returncode, app


@pytest.fixture
def deploys(tmp_path: Path) -> Deploys:
    return Deploys(tmp_path)


def test_an_unchanged_app_is_compiled_once(deploys: Deploys) -> None:
    assert deploys.run()[0] == 0
    code, app = deploys.run(test="another test", gen="made by the build")
    assert (code, deploys.compiles()) == (0, 1)
    web = app / "build/web"
    assert (web / "main.dart.js").read_text() == "main"
    assert (web / "assets/font").exists()
    # tutor_deploy.sh refuses a build that is older than the sources beside it.
    built = (web / "main.dart.js").stat().st_mtime_ns
    assert built >= (app / "lib/main.dart").stat().st_mtime_ns


@pytest.mark.parametrize("part", ["main", "firebase", "lock", "flutter", "core"])
def test_a_changed_input_is_compiled(deploys: Deploys, part: str) -> None:
    deploys.run()
    code, _ = deploys.run(**{part: "new"})
    assert (code, deploys.compiles()) == (0, 2)


def test_a_failed_build_is_not_kept(deploys: Deploys) -> None:
    deploys.codes(1)
    assert deploys.run()[0] == 1
    assert deploys.run()[0] == 0
    assert deploys.compiles() == 2


def test_a_queued_build_asks_again_from_the_same_folder(deploys: Deploys) -> None:
    deploys.codes(75, 75)
    assert deploys.run()[0] == 0
    assert deploys.compiles() == 3


def test_only_the_newest_builds_are_kept(deploys: Deploys) -> None:
    for n in range(5):
        deploys.run(main=f"main {n}")
    assert len(list(deploys.cache.iterdir())) == 3
    deploys.run(main="main 4")
    assert deploys.compiles() == 5


def test_the_deploy_builds_through_it() -> None:
    deploy = (SCRIPTS / "deploy.sh").read_text(encoding="utf-8")
    assert '"$SNAP/scripts/build_web.sh" "$SNAP/app"' in deploy
    assert '"$SNAP/scripts/build_server.sh" "$SNAP"' in deploy
