# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The start page's own step bar: what shows until the app draws (web/index.html)."""

from __future__ import annotations

import json
import re
import shutil
import subprocess
from pathlib import Path
from typing import Any

import pytest

PAGE = Path(__file__).resolve().parents[2] / "app" / "web" / "index.html"
NODE = shutil.which("node")
pytestmark = pytest.mark.skipif(NODE is None, reason="no node")

# A page small enough to run the script in: elements that keep what is set on
# them, the clock, the two events and the network's list of files.
STUB = """
const element = () => {
  const kids = {};
  return {children: [], className: '', textContent: '', attributes: {},
    querySelector(name) { return (kids[name] ??= element()); },
    querySelectorAll(name) { return (kids[name] ??= [element(), element()]); },
    setAttribute(name, value) { this.attributes[name] = value; },
    append(kid) { this.children.push(kid); }, remove() { this.gone = true; }};
};
const box = element(), heard = {}, booted = [];
let now = 0, files, ticks = 0;
globalThis.window = globalThis;
globalThis.location = {hash: process.argv[1]};
globalThis.document = {getElementById: () => box, createElement: element,
  body: {appendChild: (script) => booted.push(script.src)}};
Object.defineProperty(globalThis, 'performance', {value: {now: () => now}});
globalThis.PerformanceObserver = class {
  constructor(told) { files = (...names) => told({getEntries: () =>
    names.map(([name, responseStatus]) => ({name, responseStatus}))}); }
  observe() {} disconnect() { this.off = true; }
};
globalThis.setInterval = () => ++ticks;
globalThis.clearInterval = () => --ticks;
globalThis.setTimeout = (run) => { heard.late = run; };
globalThis.BroadcastChannel = class { postMessage() {} close() {} };
globalThis.addEventListener = (name, run) => { heard[name] = run; };
const shown = () => ({
  count: box.querySelector('b').textContent, name: box.querySelector('svg').querySelector('title').textContent,
  left: box.querySelectorAll('small')[0].textContent, time: box.querySelectorAll('small')[1].textContent,
  bar: box.querySelector('div').children.map((part) => part.className || '-').join(' '),
  spoken: box.querySelector('[role]').textContent, gone: !!box.gone, ticks, booted: booted.length});
const out = [];
const look = () => out.push(shown());
"""
AT = "https://pc/app/"
# The steps the app takes once the page is through: still to come on the page.
APP = 25
TO_COME = " -" * APP


def _run(steps: str, route: str = "") -> list[dict[str, Any]]:
    """What the page shows at each ``look()`` of ``steps``."""
    scripts = re.findall(r"<script>(.*?)</script>", PAGE.read_text("utf-8"), re.DOTALL)
    code = "\n".join([STUB, *scripts, steps, "console.log(JSON.stringify(out));"])
    done = subprocess.run(
        [str(NODE), "-e", code, "--", route],
        capture_output=True,
        text=True,
        timeout=30,
        check=False,
    )
    assert done.returncode == 0, done.stderr
    shown: list[dict[str, Any]] = json.loads(done.stdout)
    return shown


def test_each_file_that_arrives_is_a_step() -> None:
    first, starter, engine, app = _run(f"""
        look();
        now = 7400; files(['{AT}flutter_bootstrap.js', 200]); look();
        files(['https://cdn/x/chromium/canvaskit.wasm', 0]); look();
        now = 125000; files(['{AT}main.dart.js', 200], ['{AT}other.js', 200]); look();
    """)
    assert (first["count"], first["name"], first["left"]) == (
        f"1/{7 + APP}",
        "Starter",
        6 + APP,
    )
    assert (first["time"], first["bar"]) == ("0:00", "runs - - - - - -" + TO_COME)
    assert first["booted"] == 1
    assert (starter["count"], starter["name"]) == (f"2/{7 + APP}", "App")
    assert starter["time"] == "0:07"
    # A later file came first: one more is done, the step shown still runs.
    assert (engine["count"], engine["name"]) == (f"3/{7 + APP}", "App")
    assert engine["bar"] == "done done runs - - - -" + TO_COME
    assert (app["count"], app["name"], app["left"]) == (
        f"4/{7 + APP}",
        "Drawing",
        3 + APP,
    )
    assert app["time"] == "2:05"
    assert app["spoken"] == "Downloading the drawing code, step 4 of 32"


def test_a_file_that_failed_is_no_step_done() -> None:
    (shown,) = _run(f"files(['{AT}flutter_bootstrap.js', 503]); look();")
    assert shown["count"] == f"1/{7 + APP}"


def test_the_last_step_stays_until_the_app_draws() -> None:
    names = [
        "flutter_bootstrap.js",
        "main.dart.js",
        "canvaskit.js",
        "canvaskit.wasm",
        "assets/FontManifest.json",
        "assets/fonts/MaterialIcons-Regular.otf",
    ]
    files = ", ".join(f"['{AT}{name}', 200]" for name in names)
    starts, drawn = _run(f"""
        now = 3725000; files({files}); look();
        heard['flutter-first-frame'](); look();
    """)
    assert (starts["count"], starts["name"], starts["left"]) == (
        f"7/{7 + APP}",
        "Start",
        APP,
    )
    assert (starts["time"], starts["gone"]) == ("1:02:05", False)
    assert (drawn["gone"], drawn["ticks"]) == (True, 0)


@pytest.mark.parametrize("route", ["learn", "review", "rework", "edit"])
def test_asking_the_open_window_is_a_step_too(route: str) -> None:
    asks, boots = _run("look(); heard.late(); look();", f"#/{route}/a/b")
    assert (asks["count"], asks["name"], asks["booted"]) == (
        f"1/{8 + APP}",
        "Window",
        0,
    )
    assert (boots["count"], boots["name"], boots["booted"]) == (
        f"2/{8 + APP}",
        "Starter",
        1,
    )
