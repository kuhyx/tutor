"""The Python side of runner_twin_test.dart: one JSON job in, its answer out."""

from __future__ import annotations

import json
import logging
import sys
from typing import Any

import code_runner as cr


def _entry(language: str, text: str) -> object:
    try:
        found = cr.parse_starter(language, text)
    except cr.RunnerError as err:
        logging.getLogger(__name__).info("no entry: %s", err)
        return str(err)
    return [found.cls, found.name, list(found.params)]


def _statement(text: str) -> object:
    return {
        "starter": cr.extract_starter(text),
        "examples": [
            [e.n, e.args, e.expected, e.order] for e in cr.parse_examples(text)
        ],
    }


def _run(job: dict[str, Any]) -> object:
    done = cr.run(
        job["language"],
        job["code"],
        job["starter"],
        [
            cr.Example(at + 1, e["args"], e["expected"], e["order"])
            for at, e in enumerate(job["examples"])
        ],
    )
    return [[r.actual, r.ok, r.stdout, r.error] for r in done]


def _script(code: str) -> object:
    done = cr.run_script(code, limits=cr.Limits(timeout_s=3.0))
    return [done.returncode, done.timed_out, done.stdout, done.stderr]


def main() -> None:
    """Answer the job on stdin."""
    job = json.load(sys.stdin)
    answer = {
        "starters": [_entry(*one) for one in job["starters"]],
        "statements": [_statement(one) for one in job["statements"]],
        "runs": [_run(one) for one in job["runs"]],
        "scripts": [_script(one) for one in job["scripts"]],
    }
    json.dump(answer, sys.stdout)


main()
