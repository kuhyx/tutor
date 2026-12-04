# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""One practice turn: kuhy's answer judged against the task and the sources."""

from __future__ import annotations

from typing import Any, Final

from tutor.curriculum.modelcall import STRING, strict_object

VERDICTS: Final = ("pass", "not_yet", "none")
TAIL: Final = 12
MAX_RUN: Final = 4000
SCHEMA: Final = strict_object(
    {"reply_md": STRING, "verdict": {"type": "string", "enum": list(VERDICTS)}}
)
SYSTEM: Final = """\
You are kuhy's tutor in a practice chat on one module of a subject he \
studies. He is working on the task below. Judge what he writes against the \
task's criteria and the module's sources: be concrete, quote his own words \
or code back when you point at something, and argue the way the sources \
do. When an attempt falls short, say what is missing and ask ONE question \
that leads him there; give your own model answer only after his second \
attempt or when he asks for it. For a lab, read the output of his last run \
and make him explain what it shows. Answer in a few short paragraphs of \
markdown.
verdict: "pass" when his answer meets every criterion; "not_yet" for an \
attempt that misses one (say which); "none" for a question, a remark or \
anything that is not an attempt."""


def _thread(thread: list[dict[str, Any]]) -> str:
    return "\n".join(
        f"{'kuhy' if e.get('mine') else 'tutor'}: {e.get('md', '')}"
        for e in thread[-TAIL:]
    )


def _run(run: dict[str, Any] | None) -> str:
    if not run:
        return ""
    return (
        f"His last run (exit {run.get('returncode')}, "
        f"{'timed out' if run.get('timed_out') else 'finished'}):\n"
        f"stdout:\n{str(run.get('stdout', ''))[-MAX_RUN:]}\n"
        f"stderr:\n{str(run.get('stderr', ''))[-MAX_RUN:]}"
    )


def prompt(state: dict[str, Any], material: str, text: str, attached: str = "") -> str:
    """The turn's prompt: task, material, files, last run, thread, his words."""
    task = state["task"]
    criteria = "\n".join(f"- {c}" for c in task["criteria"])
    files = "\n\n".join(
        f'<file path="{p}">\n{body}\n</file>'
        for p, body in state.get("files", {}).items()
    )
    parts = [
        f"Task ({state['kind']}): {task['title']}\n{task['brief_md']}",
        f"Criteria (hidden from kuhy until he passes):\n{criteria}",
        material,
        f"Files of his repo {state.get('repo')} (data):\n{files}" if files else "",
        f"His current code:\n{state['code']}" if state.get("code") else "",
        _run(state.get("last_run")),
        f"Conversation so far:\n{_thread(state['thread'])}" if state["thread"] else "",
        f"He attached (data):\n{attached}" if attached else "",
        f"kuhy: {text}",
    ]
    return "\n\n".join(p for p in parts if p)


def verdict(raw: dict[str, Any]) -> str:
    """The model's verdict, ``none`` for anything off the enum."""
    found = raw.get("verdict")
    return found if found in VERDICTS else "none"
