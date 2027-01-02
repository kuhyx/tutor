"""What the Python clock and credit say to the events of a test."""

import json
from pathlib import Path
import sys

from tutor import clock, credit
from tutor.clock import BlockReady, EngagementClock
from tutor.ledger_io import Paths


def tick(job):
    """A whole session, with what it said after each event."""
    own = EngagementClock(
        0.0, carry_in=job["carry"], busy=[tuple(s) for s in job["busy"]]
    )
    said = []
    for name, at, more in job["events"]:
        if name == "tutor":
            own.tutor_message(at)
        elif name == "reply":
            own.user_reply(at, more[0], low_effort=more[1])
        elif name == "restart":
            own.server_restarted(at, pending_at=more)
        elif name == "excuse":
            own.excuse_restart(at)
        elif name == "reopen":
            own.reopened(at)
        elif name == "posed":
            own.check_posed(at)
        elif name == "result":
            own.check_result(at, passed=more)
        else:
            own.check_dropped()
        said.append(
            [
                own.snapshot(),
                own.snapshot(at + 45.0),
                own.snapshot(at + 700.0),
                own.open_window(pending=False),
                own.open_window(pending=True),
                [
                    [
                        b.block,
                        b.active_seconds,
                        b.ended_at,
                        b.checks_passed,
                        b.checks_total,
                    ]
                    for b in own.ready_blocks()
                ],
            ]
        )
    return [said, own.counted, own.active_seconds]


def pay(job):
    """The receipts of some credits on one ledger."""
    paths = Paths(data_dir=Path(job["folder"]), key_file=Path(job["key"]))
    said = []
    for session, minutes, last, now, taught in job["steps"]:
        got = credit.credit_span(
            BlockReady(*last), minutes, session, paths=paths, now=now, **taught
        )
        said.append(
            [
                [
                    got.recorded,
                    got.minutes,
                    got.minutes_today,
                    got.entry_id,
                    got.error,
                ],
                sorted(credit.session_minutes(session, paths=paths)),
                credit.target_minutes(now, paths=paths),
                credit.local_day(now),
            ]
        )
    return said


job = json.load(sys.stdin)
assert clock.STALLED == job["stalled"]
json.dump(
    {
        "clock": [tick(one) for one in job["clock"]],
        "credit": [pay(one) for one in job["credit"]],
    },
    sys.stdout,
)
