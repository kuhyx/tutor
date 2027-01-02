/// The programs that call a solution inside the sandbox.
///
/// They are Python and JavaScript because the solutions are.
library;

/// Calls a solution in Python.
const String pythonHarness = r'''
"""Runs inside the sandbox: call the solution once, write result.json."""

from __future__ import annotations

import json
import os
from pathlib import Path
import sys
import tempfile
import time
from typing import Any

PRELUDE = (
    "from typing import *\n"
    "import bisect, collections, functools, heapq, itertools, math\n"
    "import operator, re, string\n"
)
MAX_MESSAGE = 300


def describe(exc: BaseException) -> str:
    return f"{type(exc).__name__}: {exc}"[:MAX_MESSAGE]


def write_result(root: Path, payload: dict[str, object]) -> None:
    # Unique name + rename: a symlink the solution planted at result.json is
    # replaced by this file, never followed.
    handle, name = tempfile.mkstemp(dir=root, prefix=".result-")
    with os.fdopen(handle, "w", encoding="utf-8") as out:
        json.dump(payload, out)
    Path(name).replace(root / "result.json")


def call(root: Path, spec: dict[str, Any]) -> object:
    namespace: dict[str, Any] = {"__name__": "solution"}
    exec(PRELUDE, namespace)
    source = (root / "solution.py").read_text(encoding="utf-8")
    exec(compile(source, "solution.py", "exec"), namespace)
    owner, name = spec["cls"], str(spec["fn"])
    if owner is None:
        target = namespace.get(name)
    else:
        cls = namespace.get(str(owner))
        target = getattr(cls() if cls else None, name, None)
    if target is None:
        message = f"name {owner or name!r} is not defined"
        raise NameError(message)
    return target(*spec["args"])


def main(directory: str) -> None:
    root = Path(directory)
    spec = json.loads((root / "input.json").read_text(encoding="utf-8"))
    started = time.perf_counter()
    try:
        value = call(root, spec)
        payload: dict[str, object] = {
            "ok": True,
            "value": json.loads(json.dumps(value)),
        }
    except BaseException as exc:
        payload = {"ok": False, "error": describe(exc)}
    payload["ms"] = (time.perf_counter() - started) * 1000
    sys.stdout.flush()
    write_result(root, payload)


if __name__ == "__main__":
    main(sys.argv[1])
''';

/// Calls a solution in JavaScript or TypeScript.
const String nodeHarness = r'''
"use strict";
// Runs inside the sandbox: call the solution once, write result.json.
const fs = require("node:fs");
const path = require("node:path");

const root = process.argv[2];
const spec = JSON.parse(fs.readFileSync(path.join(root, "input.json"), "utf8"));
const IDENT = /^[A-Za-z_$][\w$]*$/;

function describe(e) {
  const name = e && typeof e.name === "string" ? e.name : "Error";
  const message = e && e.message !== undefined ? e.message : String(e);
  return `${name}: ${message}`.slice(0, 300);
}

function writeResult(payload) {
  // Unique name + rename: a symlink planted at result.json is replaced, never followed.
  const unique = path.join(root, `.result-${process.pid}-${Math.random().toString(36).slice(2)}`);
  fs.writeFileSync(unique, JSON.stringify(payload), { flag: "wx" });
  fs.renameSync(unique, path.join(root, "result.json"));
}

function load(target) {
  if (!IDENT.test(target)) throw new TypeError("bad entry name");
  if (spec.typescript) return require(path.join(root, "solution.cts")).__entry;
  const source = fs.readFileSync(path.join(root, "solution.js"), "utf8");
  return new Function(`${source}\n;return ${target};`)();
}

function call() {
  const entry = load(spec.cls || spec.fn);
  if (spec.cls) return new entry()[spec.fn](...spec.args);
  return entry(...spec.args);
}

const started = process.hrtime.bigint();
let payload;
try {
  const value = call();
  payload = { ok: true, value: value === undefined ? null : JSON.parse(JSON.stringify(value)) };
} catch (e) {
  payload = { ok: false, error: describe(e) };
}
payload.ms = Number(process.hrtime.bigint() - started) / 1e6;
writeResult(payload);
''';
