"""The Python relay's answers for ``relay_base_twin_test.dart``."""

import asyncio
import json
import logging
from pathlib import Path
import sys

from crdt_sync import Argon2Params

from tutor.cards import CardError
from tutor.curriculum.errors import RequestError as CurriculumError
from tutor.outage import ClaudeUnavailableError
from tutor.relay import config, e2e, errors
from tutor.relay.done import DoneMap
from tutor.relay.rtdb import Rtdb
from tutor.session import SessionError

logging.disable(logging.CRITICAL)


def raised(case):
    """The exception that ``case`` stands for."""
    kind, *rest = case
    if kind == "coded":
        code, extra = rest
        return errors.RequestError("why", code=code, extra=extra)
    if kind == "outage_of":
        err = CurriculumError("bad_request", "why")
        err.__cause__ = ClaudeUnavailableError(*rest)
        return err
    return {
        "outage": lambda: ClaudeUnavailableError(*rest),
        "session": lambda: SessionError(*rest),
        "card": lambda: CardError(*rest),
        "value": lambda: ValueError(*rest),
    }[kind]()


def done(job):
    """What the done map keeps of a file, and the file after it."""
    path = Path(job["folder"]) / "python.jsonl"
    path.write_text(job["text"], encoding="utf-8")
    found = DoneMap(path, job["now"])
    found.add("new", 1791000000.5, "żółw", "turn", {"ok": True, "x": 1.0})
    ids = job["ids"]
    return {
        "rows": [found.get(rid) for rid in ids],
        "devices": [found.dev_of(rid) for rid in ids],
        "text": path.read_text(encoding="utf-8"),
    }


async def tree(job):
    """Unlock with the header that Dart made, read its nodes, write others."""

    async def token():
        return job["token"]

    db = Rtdb.under(job["namespace"], job["url"], token)
    weak = Argon2Params(**job["params"])
    await config.seal(db, job["passphrase"], weak)
    read = {path: await db.get(path) for path in job["read"]}
    for path, value in job["write"].items():
        await db.put(path, value)
    await db.aclose()
    return read


job = json.load(sys.stdin)
json.dump(
    {
        "failures": [
            errors.result_of(errors.classify(raised(c))) for c in job["errors"]
        ],
        "done": done(job["done"]),
        "read": asyncio.run(tree(job["tree"])),
        "clear": list(e2e.RULES.clear),
        "units": {name: sorted(keep) for name, keep in e2e.RULES.units.items()},
    },
    sys.stdout,
)
