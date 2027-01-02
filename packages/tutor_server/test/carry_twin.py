"""What the Python carry bank, forecast and minutes say of each ledger."""

import dataclasses
import json
import logging
from pathlib import Path
import sys

from tutor import carry, forecast, progress, today_minutes
from tutor.ledger_io import Paths

logging.disable(logging.CRITICAL)
JOB = json.load(sys.stdin)


def plain(one):
    """A record with its days as text."""
    return {
        k: v if isinstance(v, int) else str(v)
        for k, v in dataclasses.asdict(one).items()
    }


out = []
for case in JOB["cases"]:
    now = case["now"]
    paths = Paths(data_dir=Path(case["root"]), key_file=Path(JOB["key"]))
    met = carry.met_now(now, paths=paths)
    days = forecast.month_days(met.day)
    inputs = forecast.inputs_of(met, days, carry.paid_now(paths))
    try:
        sim = forecast.parse_simulation(case["sim"], met.day)
        walked = forecast.lines(forecast.walk(inputs, sim))
    except ValueError as err:
        logging.warning("refused, as in Dart: %s", err)
        walked = ["refused"]
    said = [
        plain(carry.bank_now(now, paths=paths)),
        plain(met),
        forecast.node(inputs),
        walked,
        list(today_minutes.today(now, paths=paths)),
        progress.ledger_minutes_by_day(paths),
    ]
    spent = [carry.spend(paths=paths, now=now + n) for n in range(2)]
    out.append([*said, [one and plain(one) for one in spent]])
json.dump(out, sys.stdout)
