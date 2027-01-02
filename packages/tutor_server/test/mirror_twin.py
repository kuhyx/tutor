"""The events and values of Python's ``Mirror`` for ``mirror_twin_test.dart``."""

import json
import sys

from tutor.relay.local_first import Mirror, _clean


def parts(path):
    """A path as the mirror of Python takes it."""
    return tuple(path.split("/"))


def main():
    """Play the writes; print what each listener hears and what is there."""
    job = json.load(sys.stdin)
    mirror = Mirror()
    subs = [mirror.subscribe(parts(path), start) for path, start in job["listeners"]]
    asked, heard = [], [[] for _ in subs]

    def drain():  # at once: a later write changes the value in the event
        for sub, had in zip(subs, heard, strict=True):
            had += [
                json.loads(json.dumps(sub.queue.get_nowait()))
                for _ in range(sub.queue.qsize())
            ]

    drain()
    for op, path, value in job["writes"]:
        if op == "patch":
            kept = _clean(value, job["ms"]) or {}
            mirror.patch(parts(path), {key: kept.get(key) for key in value})
        else:
            getattr(mirror, op)(parts(path), _clean(value, job["ms"]))
        drain()
        asked.append(
            [[mirror.get(parts(p)), mirror.knows(parts(p))] for p in job["asked"]]
        )
    json.dump({"heard": heard, "asked": asked}, sys.stdout)


main()
