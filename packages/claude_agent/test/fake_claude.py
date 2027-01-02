"""A made-up Claude Code: it says what the prompt asks for, in its JSON lines."""

import json
import os
import sys
import time


def say(**message):
    print(json.dumps(message), flush=True)


def heard():
    line = sys.stdin.readline()
    return json.loads(line) if line else None


def result(text, **more):
    say(type="result", subtype="success", is_error=False, result=text, **more)


if "deaf" in sys.argv[-1]:
    time.sleep(60)
mode = os.environ.get("FAKE_MODE", "")
if mode == "dies":
    print("sandbox: no", file=sys.stderr)
    sys.exit(3)
hello = heard()
print("[SandboxDebug] not for us", flush=True)
if mode == "refuses":
    answer = {"subtype": "error", "error": "no such hook event"}
else:
    answer = {"subtype": "success", "response": {}}
answer["request_id"] = hello["request_id"]
say(type="control_response", response=answer)
turn = 0
while (message := heard()) is not None:
    turn += 1
    text = message["message"]["content"]
    say(type="system", subtype="init", turn=turn)
    if text == "env":
        result(json.dumps(dict(os.environ)), argv=sys.argv[1:], cwd=os.getcwd())
    elif text == "hello":
        result(json.dumps(hello))
    elif text == "hooks":
        said = []
        for name in ("hook_0", "hook_1", "hook_9"):
            request = {"subtype": "hook_callback", "callback_id": name}
            request["input"] = {"tool_name": name}
            say(type="control_request", request_id=f"c_{name}", request=request)
            said.append(heard()["response"])
        request = {"subtype": "mcp_message"}
        say(type="control_request", request_id="m", request=request)
        said.append(heard()["response"])
        result(json.dumps(said))
    elif text == "error and end":
        say(
            type="result",
            subtype="success",
            is_error=True,
            result="API Error: 529",
            api_error_status=529,
        )
        sys.exit(1)
    elif text == "end well":
        sys.exit(0)
    elif text == "end badly":
        sys.exit(7)
    elif text == "broken":
        print('{"type": "assist', flush=True)
        say(type="assistant")
    elif text == "cut":
        print('{"type": "assist', end="", flush=True)
        sys.exit(0)
    elif text == "answer and end":
        result("bye")
        sys.exit(0)
    else:
        result(json.dumps(text, ensure_ascii=False))
if mode == "stays":
    time.sleep(60)
