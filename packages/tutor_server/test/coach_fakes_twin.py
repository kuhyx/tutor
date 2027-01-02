"""The model, the ids and the runners for ``coach_twin_test.dart``."""

import itertools
import json
from pathlib import Path
import subprocess
from types import SimpleNamespace

import code_runner as cr
import sql_drills as sd

from tutor import coach_program, sources
from tutor.relay import lc_cards, lc_exit, lc_reply, lc_state, lc_turn


def run_problem(statement, code, dialect):
    """A result for each word that says how it goes."""
    del statement
    if "no docker" in code:
        msg = "no docker here"
        raise sd.EngineError(msg)
    if "no examples" in code:
        msg = "no Output table"
        raise sd.NoExamplesError(msg)
    results = {
        "right": sd.RunResult(True, None, ["a"], [["1"]], [["1"]], True),
        "wrong": sd.RunResult(
            True, None, ["a", "b"], [["ż", "2"]] * 12, [["1"]], False
        ),
        "fails": sd.RunResult(False, f"ERROR {dialect}", [], [], [["1"]], False),
    }
    return [results[word] for word in code.split() if word in results]


def run_code(lang, code, starter, examples):
    """Each example goes as the code says."""
    del lang, starter
    if "no sandbox" in code:
        msg = "no sandbox here"
        raise cr.RunnerError(msg)
    return [
        cr.CaseResult(
            n=one.n,
            input=one.args,
            expected=one.expected,
            actual=one.expected if "right" in code else ["ż", None, 1.5] * 60,
            ok="right" in code,
            error="TypeError: ż" if "crash" in code else None,
        )
        for one in examples
    ]


class KeptRun:
    """One call to a fake coach that serves them all, for the ``Popen`` of it."""

    def __init__(self, kept, line):
        """Say which call it is; the caller writes the rest."""
        self.stdin, self.stdout = kept.stdin, kept.stdout
        self.stdin.write(json.dumps(line[-1]) + "\n")

    def __enter__(self):
        """Nothing was started."""
        return self

    def __exit__(self, *_):
        """Nothing ends."""


def keep(program):
    """Let one fake coach answer all calls; it ends with this process."""
    pipe = subprocess.PIPE
    kept = subprocess.Popen(
        [program, "serve"], stdin=pipe, stdout=pipe, encoding="utf-8"
    )
    coach_program.subprocess = SimpleNamespace(
        PIPE=pipe, Popen=lambda line, **_: KeptRun(kept, line)
    )


def begin(engine, case):
    """Each question is written down and gets the next answer."""
    del engine
    home = Path(case["root"]).parent
    sources.CACHE_DIR = home / "sources"
    program = home / "home/.local/bin/leetcode-coach"
    program.chmod(0o755)
    if case["kept"]:
        keep(program)
    replies, ids = itertools.cycle(case["replies"]), itertools.count(1)

    def ask(rules, prompt, form):
        """The next answer."""
        with (home / "asked.txt").open("a") as file:
            file.write(json.dumps([rules, prompt, form]) + "\n")
        return next(replies)

    def ask_or_local(rules, prompt, form):
        """The next answer, and who gave it."""
        got = ask(rules, prompt, form)
        return got, got.get("local")

    lc_turn.ask_model = ask
    lc_reply.ask_or_local = lc_exit.ask_or_local = lc_cards.ask_or_local = ask_or_local
    lc_state.secrets = SimpleNamespace(
        token_hex=lambda count: f"{next(ids):0{2 * count}x}"
    )
    sd.ensure_running = lambda **_: None
    sd.run_problem, cr.run = run_problem, run_code
