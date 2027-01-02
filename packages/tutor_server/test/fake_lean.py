"""Stands in for `lake`, for `lean` on a file, and for the Lean REPL.

As `lake env repl` it answers each JSON command that a blank line ends. As
`lake env lean FILE` it says what the words in the file ask for.
"""

import json
import os
import re
import sys
import time

FAULTS = {
    "bad": ("error", "unsolved goals"),
    "warn": ("warning", "unused variable"),
    "sly": ("warning", "declaration uses 'sorry'"),
}


def compile_file(path):
    """One message for each line with a fault; `lost` is on no card."""
    with open(path, encoding="utf-8") as file:
        lines = file.read().split("\n")
    code = 0
    for number, line in enumerate(lines, 1):
        for word, (severity, text) in FAULTS.items():
            if re.search(rf"\b{word}\b", line):
                print(f"{path}:{number}:4: {severity}: {text}\n  {line.strip()}")
                code = code or severity == "error"
        if "lost" in line:
            at = len(lines) if len(lines) > 4 else number
            print(f"{path}:{at}:0: error: unterminated comment", file=sys.stderr)
            code = 1
        if "silent" in line:
            code = 2
    sys.exit(int(code))


def answer(cmd):
    """What the REPL says on one command; None when it is not JSON."""
    if "crash" in cmd:
        sys.exit(3)
    if "hang" in cmd:
        time.sleep(30)
    if "garbage" in cmd:
        return None
    said = [
        {"severity": severity, "pos": {"line": number, "column": 4}, "data": text}
        for number, line in enumerate(cmd.split("\n"), 1)
        for word, (severity, text) in FAULTS.items()
        if re.search(rf"\b{word}\b", line)
    ]
    out = {"env": 0}
    if said:
        out["messages"] = said
    if "skip" in cmd:
        out["sorries"] = [{"goal": "True"}]
    return out


def main():
    if sys.argv[2] == "lean":
        compile_file(sys.argv[3])
    with open(os.environ["STARTS"], "a", encoding="utf-8") as file:
        file.write("x")
    part = []
    for line in sys.stdin:
        if line.strip():
            part.append(line)
        elif part:
            said = answer(json.loads("".join(part))["cmd"])
            part = []
            print("not json" if said is None else json.dumps(said, indent=1))
            print(flush=True)


main()
