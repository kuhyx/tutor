"""Runs the scripts of ``twin.dart``, each in a fork of this process.

What is slow to import, and the same for every script, is there already: half
of the time of a short script. The tutor itself is not: it reads its home when
it is imported, and each script has one of its own.

Each line that it reads is a script, or the words of any program, with its home
and its folder; the answer is the id of the line and how it ended, as
``Process.exitCode`` has it.
"""

import gc
import json
import os
import runpy
import selectors
import signal
import sys

import claude_agent_sdk
import cryptography.fernet
import httpx
import jsonschema
import requests
import schemdraw
import starlette.applications

LOADED = (claude_agent_sdk, cryptography, httpx, jsonschema, requests, schemdraw)
LOADED += (starlette,)


def become(job):
    """Make this fork the Python of a script, with files for its pipes."""
    folder = job["folder"]
    write = os.O_WRONLY | os.O_CREAT | os.O_TRUNC
    for number, (name, how) in enumerate(
        (("job", os.O_RDONLY), ("out", write), ("err", write))
    ):
        file = os.open(f"{folder}/{name}", how, 0o600)
        os.dup2(file, number)
        os.close(file)
    sys.stdin, sys.stdout = open(0, encoding="utf-8"), open(1, "w", encoding="utf-8")
    sys.stderr = open(2, "w", encoding="utf-8", buffering=1)
    os.environ["HOME"] = job["home"]
    signal.alarm(job["patience"])  # ends it, whatever it does
    if "words" in job:
        os.environ.update(job["env"])
        os.execvp(job["words"][0], job["words"])
    sys.argv = [job["script"]]


def serve():
    """Start each script at once; give the job of a fork, or None at the end."""
    wait = selectors.DefaultSelector()
    wait.register(0, selectors.EVENT_READ)
    runs, rest = {}, b""
    while True:
        for key, _ in wait.select():
            if key.fd:
                wait.unregister(key.fd)
                os.close(key.fd)
                number, pid = runs.pop(key.fd)
                code = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
                sys.stdout.write(json.dumps([number, code]) + "\n")
                sys.stdout.flush()
                continue
            got = os.read(0, 1 << 16)
            if not got:
                return None
            *lines, rest = (rest + got).split(b"\n")
            for job in map(json.loads, lines):
                pid = os.fork()
                if not pid:
                    wait.close()
                    for file in runs:
                        os.close(file)
                    return job
                file = os.pidfd_open(pid)
                runs[file] = job["id"], pid
                wait.register(file, selectors.EVENT_READ)


gc.freeze()  # so that no collection of a fork writes to the shared memory
JOB = serve()
if JOB:
    become(JOB)
    sys.path[0] = os.path.dirname(os.path.abspath(JOB["script"]))
    runpy.run_path(JOB["script"], run_name="__main__")
