"""The model, the chance and the sandbox for ``mock_twin_test.dart``."""

import json
from pathlib import Path
from types import SimpleNamespace

import code_runner as cr
import sql_fakes_twin

from tutor.relay import mock, mock_mcq, mock_sql


class Chance:
    """As ``Random`` of Dart, but each number is ``seed``."""

    def __init__(self, seed):
        """What decides all."""
        self.seed = seed

    def randrange(self, end):
        """The same for the same ``end``."""
        return self.seed % end

    def choice(self, items):
        """One of ``items``."""
        return items[self.randrange(len(items))]

    def shuffle(self, items):
        """In the way of Dart."""
        for last in range(len(items) - 1, 0, -1):
            at = self.randrange(last + 1)
            items[last], items[at] = items[at], items[last]


def run_code(lang, code, starter, examples):
    """Each example goes as the code says; a question prints its length."""
    del lang
    if "no sandbox" in code:
        msg = "no sandbox here"
        raise cr.RunnerError(msg)
    is_question = starter.startswith("def _probe")
    return [
        cr.CaseResult(
            n=one.n,
            input=one.args,
            expected=one.expected,
            actual=one.expected if "right" in code else ["ż", None, 1.5] * 60,
            ok="crash" not in code if is_question else "right" in code,
            stdout=f" {len(code)}\n",
            error="TypeError: ż" if "crash" in code else None,
        )
        for one in examples
    ]


def begin(engine, case):
    """Each question is written down and gets the next answer of its form."""
    sql_fakes_twin.begin(engine, {**case, "replies": [{}]})
    home = Path(case["root"]).parent
    counts = {}
    ids = iter(range(1, 1000))

    def ask(rules, prompt, form):
        """The next answer."""
        name = next(iter(form["properties"]))
        with (home / f"asked_{name}.txt").open("a") as file:
            file.write(json.dumps([rules, prompt, form]) + "\n")
        at = counts[name] = counts.get(name, -1) + 1
        reply = case["replies"][name][at % len(case["replies"][name])]
        if "fail" in reply:
            raise RuntimeError(reply["fail"])
        return reply

    mock_mcq.ask_model = mock_sql.ask_model = ask
    mock.secrets = SimpleNamespace(
        SystemRandom=lambda: Chance(case["seed"]),
        token_hex=lambda count: f"{next(ids):0{2 * count}x}",
    )
    cr.run = run_code
