"""The model, the ids and the database for ``sql_twin_test.dart``."""

import itertools
import json
from pathlib import Path

import sql_drills as sd

from tutor import sources
from tutor.curriculum.sql_card_spec import Outcome
from tutor.relay import sql_lesson, sql_lesson_cards, sql_model


def _broken(text):
    if "no docker" in text:
        msg = "no docker here"
        raise sd.EngineError(msg)


def run(drill_id, text):
    """What the query says of itself."""
    shown = sd.get_drill(drill_id).tables
    _broken(text)
    if "fails" in text:
        return sd.RunResult(
            ok=False,
            error="ERROR 1064 (42000): żółw",
            columns=[],
            rows=[],
            expected_rows=[["1"]],
            match=False,
            missing_rows=[["1"]],
        )
    rows = [["a", "1"], ["NULL", "🐢"]]
    if "empty" in text:
        rows = []
    if "long" in text:
        rows = [[str(n), "x"] for n in range(700)]
    right = "right" in text
    return sd.RunResult(
        ok=True,
        error=None,
        columns=[*shown][:1] + ["n"],
        rows=rows,
        expected_rows=[["a", "1"]],
        match=right,
        cell_diff=[] if right else [(n, 1, None, row[1]) for n, row in enumerate(rows)],
        extra_rows=rows[1:],
        note="żółw" if right else None,
    )


def query(schema, text):
    """The result of a card: its length stands for the schema."""
    _broken(text)
    if "HAVING" in text:
        return Outcome(ok=False, code=1111)
    if "IS NULL" in text:
        return Outcome(ok=True)
    return Outcome(ok=True, rows=((str(len(schema)),), ("NULL",)))


def begin(engine, case):
    """Each question is written down and gets the next answer."""
    del engine
    home = Path(case["root"]).parent
    sources.CACHE_DIR = home / "sources"
    replies, ids = itertools.cycle(case["replies"]), itertools.count(1)

    def note(line):
        """One line of what was asked."""
        with (home / "asked.txt").open("a") as file:
            file.write(json.dumps(line) + "\n")

    def ask(rules, prompt, form):
        """The next answer."""
        note([rules, prompt, form])
        return next(replies), None

    def save(raw):
        """The id of a drill that is there."""
        spec = sd.DrillSpec.from_mapping(raw)
        note(["save", spec.digest()])
        _broken(spec.reference_sql)
        if "refuse" in spec.reference_sql:
            msg = "reference output is empty"
            raise sd.SpecError(msg)
        return "01_pivot_sum"

    def hex_id(count):
        """The next id of a lesson."""
        return f"{next(ids):0{2 * count}x}"

    sd.ensure_running = lambda: None
    sd.run, sd.save_generated = run, save
    sql_model.ask_or_local = sql_lesson.ask_or_local = ask
    sql_lesson.secrets.token_hex = hex_id
    sql_lesson_cards.run_query = query
