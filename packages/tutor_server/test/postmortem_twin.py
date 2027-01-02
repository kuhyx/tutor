"""The post-mortems of a job by the Python code, one step after the other.

It builds the subject and the files of the guard, copies them for the Dart side
and then does the steps. Every call of the model, message on the desktop and
call of the todo app is kept.
"""

import json
import logging
import os
from pathlib import Path
import shutil
import sys

JOB = json.load(sys.stdin)
root = Path(JOB["home"]) / "data"
guard = Path(JOB["home"]) / "guard"
os.environ.update(
    TUTOR_DATA=str(root),
    TUTOR_KEY=JOB["key"],
    TUTOR_GUARD_DATA=str(guard),
    TUTOR_THEORY_PHASE=str(guard / "theory_phase.json"),
)
os.environ["TUTOR_TODO_" + "TOKEN_FILE"] = JOB["key"] + ".todo"

from tutor import coach_program
from tutor.curriculum.context import Context
from tutor.curriculum.errors import RequestError
from tutor.postmortem import cli, dry, future, progress, todo, watch
from tutor.tests import _pm
from tutor.tests.conftest import KEY

logging.disable(logging.CRITICAL)
NOW = JOB["now"]
Path(JOB["key"]).write_bytes(KEY)
Path(JOB["key"] + ".todo").write_text("secret\n")
calls, shown, posted, printed, ran = [], [], [], [], []
todo_up = [False]


def model(system, prompt, schema):
    """An analysis, or the verdicts of the judge; the first analysis fails."""
    if "verdicts" in schema["properties"]:
        listed = json.loads(prompt.rsplit("Cards:\n", 1)[1])
        got = {"verdicts": [{"id": c["id"], "why": "", "broken": []} for c in listed]}
    else:
        got = _pm.reply()
        if not any(call[3] == "down" for call in calls):
            got = "down"
    calls.append([system, prompt, schema, got])
    if got == "down":
        raise RequestError("model_error", "the model said no")
    return got


def post(url, headers, message):
    """The todo app: away at first, then it answers with an event stream."""
    posted.append([url, dict(headers), message])
    if not todo_up[0]:
        raise todo.TodoError("down")
    text = {"result": {"content": [{"text": "filed żółw"}]}}
    return {"Mcp-Session-Id": "s1"}, f"event: x\ndata: {json.dumps(text)}\n"


def run(argv):
    """Systemd: nothing is active, and each start works."""
    kept = [a for a in argv if not a.startswith(("--working", "-E"))]
    ran.append([a for a in kept if a not in {sys.executable, "-m", "tutor"}])
    return 3 if "is-active" in argv else 0


progress.notify = lambda *said: shown.append(list(said))
todo.flush.__defaults__ = (post,)
coach_program.call = lambda name: f"# {name} żółw"
for module in (watch, future):
    module.time = type("T", (), dict(vars(module.time)) | {"time": lambda: NOW})
ctx = Context(
    root,
    clock=lambda: int(NOW * 1000),
    model=model,
    draft=model,
    outline=model,
    fetch=lambda url: b"{}",
    device="pc",
)
if JOB["open"]:  # the module that comes later has cards to renew
    made = _pm.module
    _pm.module = lambda *args, **kw: made(*args, **kw | {"status": "ready"})
_pm.unit_subject(ctx)
at = int(NOW)
_pm.history("p1", ("Accepted", at - 500, "def one(): return 1"))
_pm.history(
    "p2",
    ("Wrong Answer", at - 9000, "x = 1"),
    ("Runtime Error", at - 8700, "ż" * 1600),
    ("Wrong Answer", at - 8600, "x  =  1"),
    ("Accepted", at - 8000, "def two(): return 2"),
)
_pm.history("p3", ("Accepted", at - 100, "def three():  return 1"))
_pm.history("p4", ("Time Limit Exceeded", at - 90, ""))
_pm.attempts("p1", [at - 1000, at - 900, at - 600, at - 10])
solves = ["p4", "p1", "p2", "p3"]
_pm.write_rows(
    "finish",
    _pm.guard_row(solves=["p1"], unit="other", at=NOW),
    _pm.guard_row(solves=solves, at=NOW - JOB["age"]),
    _pm.guard_row(solves=solves, at=NOW) | {"day": "forged"},
)
shutil.copytree(JOB["home"], JOB["copy"])
main = lambda *args: cli.main(list(args), lambda _: ctx)


def approve(*args):
    """The approved part, or why it is refused."""
    try:
        return future.main([_pm.UNIT, *args], lambda _: ctx)
    except RequestError as err:
        logging.warning("refused, as in Dart: %s", err)
        return err.message


STEPS = {
    "ask": lambda: dry.auto(_pm.UNIT, run),
    "wish": lambda: _pm.write_rows(
        "preview", _pm.guard_row("unit_preview", ["p2", "p1"], at=NOW)
    ),
    "work": lambda: dry.work(ctx, _pm.UNIT),
    "measure": lambda: main(_pm.UNIT, "--measure"),
    "prompt": lambda: main(_pm.UNIT, "--prompt"),
    "retry": lambda: main(_pm.UNIT, "--retry"),
    "tick": lambda: watch.tick(ctx, NOW),
    "todo": lambda: todo_up.__setitem__(0, True),
    "apply": approve,
    "force": lambda: approve("--force"),
}
cli.print = dry.print = future.print = printed.append
out = []
for name in JOB["steps"]:
    printed.clear()
    out.append([STEPS[name](), list(printed)])
json.dump(
    {"out": out, "calls": calls, "shown": shown, "posted": posted, "ran": ran},
    sys.stdout,
)
