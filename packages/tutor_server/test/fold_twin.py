"""What the Python fold and log order say to one job."""

import json
import sys

from tutor.curriculum import fold, log_order


def card(state):
    return [
        state.taught_at,
        state.session,
        state.fsrs_state(),
        state.reviews,
        state.revs,
        sorted(state.flag_revs),
        state.new_at,
        state.app_good,
        state.unchecked,
        state.phone,
        [state.struggle(rev) for rev in (1, 2)],
    ]


def answer(events):
    out = fold.fold(events)
    said = {
        "cards": {" ".join(ref): card(state) for ref, state in out.cards.items()},
        "kept": [e["eid"] for e in out.kept],
        "lists": [out.dropped, out.ignored, out.undone],
        "taught": [sorted(out.taught_ids("a")), sorted(out.pc_taught_ids("a"))],
        "stranded": [e["eid"] for e in log_order.stranded(events, "pc")],
        "copies": [
            {**e, "eid": e["eid"][:10]} for e in log_order.copies(events, "pc", 5)
        ],
    }
    left = fold.without(out, {"a"})
    said["left"] = [len(left.cards), [e["eid"] for e in left.kept]]
    return said


json.dump([answer(events) for events in json.load(sys.stdin)], sys.stdout)
