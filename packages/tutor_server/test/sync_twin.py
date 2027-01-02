"""What the curriculum sync of Python does for ``sync_twin_test.dart``."""

import asyncio
import json
from pathlib import Path
import shutil
import sys
from types import SimpleNamespace

from random_lesson import JOB, NOW, begin

from tutor.relay.curriculum_sync import CurriculumSync
from tutor.relay.rtdb import Rtdb


async def token():
    """What the database of the test takes."""
    return "secret-token"


def change(home, files):
    """Write what changed, or delete it; a cache sees a new file each time."""
    for name, text in files.items():
        path = home / name
        if text is None:
            path.unlink()
            continue
        path.parent.mkdir(parents=True, exist_ok=True)
        fresh = path.with_name(path.name + ".new")
        fresh.write_text(text)
        fresh.replace(path)
    for folder in (home / "data" / "subjects").iterdir():
        if not any(folder.iterdir()):
            shutil.rmtree(folder)


async def play(case):
    """The files, the database and the queue after each sync."""
    home = Path(case["home"])
    engine = begin({"root": case["root"], "replies": [], "free": False}).engine
    rtdb = Rtdb(case["url"], token)
    paid = []

    async def stats():
        paid.append(NOW[0])

    wiring = SimpleNamespace(
        rtdb=rtdb,
        engine=engine,
        publisher=SimpleNamespace(stats=stats),
        worker=case["worker"],
        now=lambda: NOW[0],
    )
    sync, seen = None, []
    for step in case["steps"]:
        NOW[0] = step["now"]
        change(home, step["files"])
        for path, value in step["writes"]:
            await rtdb.put(path, value)
        if sync is None or step["restarts"]:
            sync = CurriculumSync(wiring)
            await sync.startup()
        else:
            await sync.sync()
        seen.append(
            {
                "nodes": {name: await rtdb.get(name) for name in case["nodes"]},
                "files": {
                    str(path.relative_to(home)): path.read_text()
                    for path in home.rglob("*")
                    if path.is_file()
                },
                "units": list(sync.queue._queue),
                "stats": len(paid),
            }
        )
    await rtdb.aclose()
    return seen


json.dump([asyncio.run(play(case)) for case in JOB["lessons"]], sys.stdout)
