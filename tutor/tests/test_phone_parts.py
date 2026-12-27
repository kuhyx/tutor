# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Phone mode's parts alone: the local tree, the probe, the small model."""

from __future__ import annotations

import asyncio
import json
import time
from types import SimpleNamespace
from typing import Any

import httpx
import pytest

from tutor import local_model, outage
from tutor.phone import llama, local_only, reach, session, units
from tutor.phone.guard import TokenGuard
from tutor.phone.local_only import LocalOnly
from tutor.relay.rtdb import ConflictError, RtdbError
from tutor.session import SessionError
from tutor.tests._cur import card
from tutor.tests._phone_mode import MODEL, SmallModel, says


def test_the_local_tree_reads_and_writes_as_rtdb_does() -> None:
    db = LocalOnly()
    db.now = lambda: 5.0

    async def go() -> None:
        assert (await db.get_etag("a/b"))[1] == "null_etag"
        stored, etag = await db.put_etag(
            "a/b", {"t": {".sv": "timestamp"}}, "null_etag"
        )
        assert stored == {"t": 5000}
        with pytest.raises(ConflictError):
            await db.put_etag("a/b", 1, "null_etag")
        await db.patch("a", {"c": 2, "d": None})
        assert await db.get("a", {"shallow": "true"}) == {"b": True, "c": True}
        ranged = {"orderBy": '"$key"', "startAt": '"c"'}
        assert await db.get("a", ranged) == {"c": 2}
        assert await db.get("a", {"startAt": '"x"'}) is None
        assert await db.get("a/c", {"shallow": "true"}) == 2
        with pytest.raises(ConflictError):
            await db.delete("a/c", if_match=etag)
        await db.delete("a/b", if_match=etag)
        await db.delete("a/c")
        assert await db.get("a") is None
        await db.patch("a", {"x": None})
        assert await db.get("a") is None

    asyncio.run(go())


def test_another_root_is_a_tree_of_its_own() -> None:
    db = LocalOnly()
    db.namespace = "sandbox/x"

    async def go() -> None:
        other = db.at("tutor")
        await other.put("a", 1)
        assert await db.get("a") is None
        assert await db.at("tutor").get("a") == 1
        assert other.root == "sandbox/x/tutor"

    asyncio.run(go())


def test_the_local_tree_has_no_way_out() -> None:
    db = LocalOnly()
    for call in (db._call("GET", "x"), db.open_stream("x"), local_only._no_token()):
        with pytest.raises(RtdbError):
            asyncio.run(call)


def test_hashes_ignore_what_each_side_derives() -> None:
    plan = {"rev": 3, "status": "approved", "modules": [{"id": "a", "needs": ["b"]}]}
    noisy = {**plan, "rev": 9}
    noisy["modules"] = [{**plan["modules"][0], "pregenerated": 2, "waiting": []}]
    assert units.base_hash(units.plan_core(noisy)) == units.base_hash(
        units.plan_core(plan)
    )
    assert units.plan_core({"rev": 1}) == {}
    assert units.card_core({"a": None, "b": 0}) == {"b": 0}
    assert units.canonical({"b": "ż", "a": 1}) == '{"a":1,"b":"ż"}'


APP: Any = None  # never called: the guard answers first


def test_an_empty_token_guards_nothing_so_it_is_refused() -> None:
    with pytest.raises(ValueError, match="needs a token"):
        TokenGuard(APP, "")


def test_a_web_socket_is_refused() -> None:
    sent: list[Any] = []

    async def send(message: Any) -> None:
        sent.append(message)

    guard: Any = TokenGuard(APP, "t")
    scope = {"type": "websocket", "headers": [(b"authorization", b"Bearer t")]}
    asyncio.run(guard(scope, None, send))
    assert sent[0]["type"].endswith("http.response.start")


def _reason(probe: reach.Reach) -> str:
    with pytest.raises(outage.ClaudeUnavailableError) as caught:
        probe.check(100.0)
    assert caught.value.resets_at == 160
    return caught.value.reason


def test_the_probe_says_why(
    tutor_sandbox: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.delenv("CLAUDE_CONFIG_DIR", raising=False)
    monkeypatch.delenv("CLAUDE_CODE_OAUTH_TOKEN", raising=False)
    answers = [False, True]
    asked: list[int] = []

    def connects() -> bool:
        asked.append(1)
        return answers.pop(0)

    probe = reach.Reach(connects)
    assert _reason(probe) == "not_logged_in"
    login = tutor_sandbox / "home/.claude/.credentials.json"
    login.parent.mkdir()
    login.write_text("{}")
    assert _reason(probe) == "network"
    assert _reason(probe) == "network"  # still fresh: no second look
    assert len(asked) == 1
    probe._at = float("-inf")
    probe.check(100.0)  # does not raise
    login.unlink()
    monkeypatch.setenv("CLAUDE_CODE_OAUTH_TOKEN", "x")
    probe.check(100.0)  # does not raise


def test_the_probe_never_waits_longer_than_its_cap(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(reach, "CAP_S", 0.01)
    monkeypatch.setenv("CLAUDE_CODE_OAUTH_TOKEN", "x")

    def slow() -> bool:
        time.sleep(0.1)
        return True

    assert _reason(reach.Reach(slow)) == "network"


def test_the_connection_itself(monkeypatch: pytest.MonkeyPatch) -> None:
    opened = SimpleNamespace(close=lambda: None)
    monkeypatch.setattr(reach.socket, "create_connection", lambda *_a, **_k: opened)
    assert reach._connects()

    def refuse(*_a: Any, **_k: Any) -> Any:
        raise OSError(101, "unreachable")

    monkeypatch.setattr(reach.socket, "create_connection", refuse)
    assert not reach._connects()


def _http(monkeypatch: pytest.MonkeyPatch, answer: Any) -> list[str]:
    """Real httpx against a scripted transport; returns the paths asked."""
    asked: list[str] = []

    def handle(_self: Any, request: httpx.Request) -> httpx.Response:
        asked.append(request.url.path)
        found = answer(request)
        if isinstance(found, Exception):
            raise found
        return found

    monkeypatch.setenv(llama.ENV, MODEL)
    monkeypatch.setattr(httpx.HTTPTransport, "handle_request", handle)
    return asked


def test_no_small_model(
    monkeypatch: pytest.MonkeyPatch, caplog: pytest.LogCaptureFixture
) -> None:
    monkeypatch.delenv(llama.ENV, raising=False)
    assert not llama.ready()
    _http(monkeypatch, lambda _r: httpx.ConnectError("refused"))
    assert llama.chat("s", [{"role": "user", "content": "x"}], {}) is None
    assert not local_model.ready()
    assert "s3cret" not in caplog.text


def test_a_loading_model_is_waited_for(monkeypatch: pytest.MonkeyPatch) -> None:
    states = [503, 503, 200]
    _http(monkeypatch, lambda _r: httpx.Response(states.pop(0)))
    monkeypatch.setattr(llama.time, "sleep", lambda _s: None)
    assert llama.ready(5.0)
    assert states == []
    states.append(503)
    assert llama.ready()  # there, only still loading


@pytest.mark.parametrize(
    "reply",
    [
        httpx.Response(500, text="s3cret"),
        httpx.Response(200, json={"choices": []}),
        httpx.Response(200, json={"choices": [{"message": {"content": "[1]"}}]}),
    ],
)
def test_a_bad_answer_is_none_and_the_secret_stays_out_of_the_log(
    monkeypatch: pytest.MonkeyPatch, caplog: pytest.LogCaptureFixture, reply: Any
) -> None:
    ok = httpx.Response(200)
    _http(monkeypatch, lambda r: reply if r.method == "POST" else ok)
    assert local_model.chat("s", [{"role": "user", "content": "x"}], {}) is None
    assert "s3cret" not in caplog.text


def test_a_prompt_too_long_is_never_sent(monkeypatch: pytest.MonkeyPatch) -> None:
    asked = _http(monkeypatch, lambda _r: httpx.Response(200))
    long = "x" * (llama.MAX_PROMPT + 1)
    assert llama.chat(long, [], {}) is None
    assert asked == []


def _phone_session(chat: Any, found: Any = None) -> session.PhoneSession:
    return session.PhoneSession(
        "the whole prompt", lambda _p: None, lambda: found, chat
    )


def test_the_small_prompt_is_short_whatever_was_said() -> None:
    seen: list[Any] = []

    def chat(system: str, messages: Any, form: Any) -> dict[str, Any]:
        seen.append((system, messages, form))
        return says("ok", "why?", is_check=True)

    made = _phone_session(chat, card("a", 1, excerpt="e" * 9000))
    history = [{"role": "user", "content": "u" * 9000}]
    history += [{"role": "assistant", "content": "prose, " * 900}] * 2
    history += [{"role": "assistant", "content": "[1]"}]
    history += [{"role": "user", "content": "hm"}]
    turn = made._teach("the whole prompt", history, {})
    assert turn is not None
    system, messages, form = seen[0]
    assert "the whole prompt" not in system
    assert messages == [{"role": "user", "content": "hm"}]  # starts with the learner
    assert len(system) < 3500
    assert form is session.FORM
    assert turn["check"] == {"question": "why?", "concept": "What is thing 1 of a?"}


def test_a_failed_check_is_asked_on_and_no_card_still_works() -> None:
    small = says("Not yet.", "And now?", verdict="fail", feedback="No loop.")
    made = _phone_session(lambda *_a: small)
    asked = json.dumps({"message": "m", "check": {"question": "Q?"}})
    history = [{"role": "user", "content": "hi"}]
    history += [{"role": "assistant", "content": asked}]
    history += [{"role": "user", "content": "it is a thing"}]
    turn = made._teach("", history, {})
    assert turn is not None
    assert turn["check_result"] == {"passed": False, "feedback": "No loop."}
    assert turn["questions"] == ["And now?"]
    assert _phone_session(lambda *_a: None)._teach("", history, {}) is None
    assert session.pending_check([]) == ""
    assert session.pending_check([{"role": "assistant", "content": "{}"}]) == ""


@pytest.mark.parametrize(
    ("text", "kind"),
    [("Please run /login", outage.ClaudeUnavailableError), ("odd", SessionError)],
)
def test_a_refused_login_is_an_outage(
    monkeypatch: pytest.MonkeyPatch, text: str, kind: type[Exception]
) -> None:
    async def fails(*_a: Any) -> Any:
        raise SessionError(text)

    monkeypatch.setattr(session.PhasedSession, "_claude", fails)
    with pytest.raises(kind):
        asyncio.run(_phone_session(None)._claude("x", None))


def test_claude_there_answers_as_claude(monkeypatch: pytest.MonkeyPatch) -> None:
    looks: list[float] = []
    monkeypatch.setattr(outage, "probe", looks.append)

    async def reply(*_a: Any) -> Any:
        return "reply"

    monkeypatch.setattr(session.PhasedSession, "ask_raw", reply)
    made = _phone_session(None)
    assert asyncio.run(made.ask_raw("x")) == "reply"
    assert len(looks) == 1
    monkeypatch.setattr(outage, "probe", None)
    assert asyncio.run(made.ask_raw("x")) == "reply"
    assert made.by == "phone_claude"


def test_the_scripted_model_is_the_one_asked(monkeypatch: pytest.MonkeyPatch) -> None:
    small = SmallModel(monkeypatch, says("hi"))
    assert llama.chat("s", [], {"type": "object"}) == says("hi")
    form = small.payloads[0]["response_format"]["json_schema"]
    assert form["schema"] == {"type": "object"}
