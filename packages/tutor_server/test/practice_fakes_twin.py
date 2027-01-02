"""The model, the ids and the sandbox for ``practice_twin_test.dart``."""

import itertools
import json
import os
from pathlib import Path

from tutor import sources
from tutor.relay import practice, rework


def begin(engine, case):
    """Each question is written down and gets the next answer."""
    del engine
    home = Path(case["root"]).parent
    sources.CACHE_DIR = home / "sources"
    replies, ids = itertools.cycle(case["replies"]), itertools.count(1)
    run = practice.cr.run_script

    def ask(rules, prompt, form):
        """The next answer."""
        with (home / "asked.txt").open("a") as file:
            file.write(json.dumps([rules, prompt, form]) + "\n")
        return next(replies)

    def ask_or_local(rules, prompt, form):
        """It and who gave it."""
        said = ask(rules, prompt, form)
        return said, said.get("local")

    def run_script(code):
        """The real one, if it is there."""
        if "no box" in code:
            msg = "no bwrap here"
            raise practice.cr.RunnerError(msg)
        return run(code)

    practice.ask_repeat = ask
    practice.ask_or_local = rework.ask_or_local = ask_or_local
    practice.store.new_id = lambda: f"{next(ids):012x}"
    practice.cr.run_script = run_script
    os.environ["TUTOR_PRACTICE_ROOT"] = case["repos"]
