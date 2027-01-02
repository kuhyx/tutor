"""What Python pays and shows for each data folder of ``credit_twin_test.dart``."""

import json
import logging
import os
from pathlib import Path
import sys

from tutor import backfill, continuing, history, review_credit, review_tag, store
from tutor import unit_credit
from tutor.curriculum.context import Context

logging.disable(logging.CRITICAL)
JOB = json.load(sys.stdin)
os.environ["TUTOR_KEY"] = JOB["key"]
store._now = lambda: "2026-12-30T10:11:12+00:00"

out = []
for case in JOB["cases"]:
    root = Path(case["root"])
    os.environ["TUTOR_DATA"] = str(root)
    now = case["now"]
    kept = store.Store(root)
    ctx = Context(root, device="pc")
    resolve = review_tag.card_modules(ctx)
    subject = case["subject"]

    def pay(units, sid, now=now, subject=subject):
        taught = {"subject": subject, "module": "m0"}
        return unit_credit.credit_units(units, sid, now=now, taught=taught)

    reviews = [
        review_credit.credit_pass(ctx.log, "pc", now + more, resolve)
        for more in (0, 3600)
    ]
    days = [
        backfill.backfill_day(root / "sessions", case["day"], pay, kept.log)
        for _ in range(2)
    ]
    done = kept.progress()["cards_done"]
    opened = [
        continuing.open_session(root / "sessions", one, done) for one in JOB["subjects"]
    ]
    view = history.View({"c0": "Front"}, case["live"], {"c0"}, set(case["hidden"]))
    out.append(
        {
            "reviews": reviews,
            "days": days,
            "open": [one and one.name for one in opened],
            "views": [
                history.session_view(root / "sessions", one, view)
                for one in case["ids"]
            ],
            "total": unit_credit.ledger_minutes_today(now),
        }
    )
json.dump(out, sys.stdout)
