"""What the Python server answers to the requests of ``web_twin_test.dart``."""

import json
import logging
import os
from pathlib import Path
import sys

from random_lesson import JOB, NOW, begin
from starlette.testclient import TestClient

from tutor import signed_state
from tutor.ledger_io import Paths
from tutor.server import create_app

KEPT = ("content-type", "location", "cache-control")


def is_refused(reply):
    """Their text is of no use to anyone."""
    return reply.status_code in {404, 405}


def body_of(reply):
    """The JSON without the trace of an error, which is that of Python."""
    if reply.headers.get("content-type") != "application/json":
        return None if is_refused(reply) else reply.text
    try:
        body = reply.json()
    except ValueError as err:
        logging.warning("a file of the page that is no JSON: %s", err)
        return reply.text
    if "traceback" in body:
        del body["traceback"], body["type"]
    return body


case = JOB["lesson"]
root = Path(case["root"])
paths = Paths(data_dir=root, key_file=Path(JOB["key"]))
os.environ.update(JOB["environment"])
signed_state.default_paths = lambda: paths
app = create_app(
    begin(case).engine,
    port=JOB["port"],
    media_dirs=(Path(JOB["media"]), Path(JOB["media"])),
)
out = []
with TestClient(app, base_url=f"http://127.0.0.1:{JOB['port']}") as client:
    tag = ""
    for ask in JOB["requests"]:
        NOW[0] = max(NOW[0], ask["at"])
        for name, text in ask["files"].items():
            Path(name).write_text(text, encoding="utf-8")
        headers = {
            name: tag if value == "TAG" else value
            for name, value in ask["headers"].items()
        }
        reply = client.request(
            ask["method"],
            ask["path"],
            content=ask["body"].encode(),
            headers=headers,
            follow_redirects=False,
        )
        tag = reply.headers.get("etag", tag)
        out.append(
            [
                reply.status_code,
                {
                    name: None if is_refused(reply) else reply.headers.get(name)
                    for name in KEPT
                },
                body_of(reply),
            ]
        )
json.dump(out, sys.stdout)
