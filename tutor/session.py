# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""One isolated Claude conversation, driven through ``claude-agent-sdk``.

The SDK spawns the ``claude`` CLI, which by default loads the user's CLAUDE.md,
rules, hooks, skills and MCP servers. :func:`isolated_options` turns every one
of those off; ``isolation.py`` proves it with a canary instead of trusting it.
The conversation lives in one long-lived task: the SDK's task group must be
entered and left by the same task, and a web request is not that.
"""

from __future__ import annotations

import asyncio
from dataclasses import dataclass, field, replace
import json
import logging
from typing import TYPE_CHECKING, Any, Final, Literal

from claude_agent_sdk import (
    ClaudeAgentOptions,
    ClaudeSDKClient,
    CLIConnectionError,
    ResultMessage,
    SystemMessage,
)

from tutor import backend_mode, model_fault, outage, revive, weak_model
from tutor.futures import settle
from tutor.models import TURN_SCHEMA, TurnError, TutorTurn
from tutor.store import data_dir
from tutor.trace import read_turn

if TYPE_CHECKING:
    from collections.abc import AsyncIterator
    from pathlib import Path

    from tutor.trace import Observer

# A user message: plain text, or content blocks (text + base64 images).
Prompt = str | list[dict[str, Any]]

# The SDK's own ``effort`` values (``ClaudeAgentOptions.effort``).
Effort = Literal["low", "medium", "high", "xhigh", "max"]

MODEL: Final = "claude-sonnet-5-5"
TURN_TIMEOUT: Final = 240.0
_logger = logging.getLogger(__name__)


class SessionError(RuntimeError):
    """The model could not produce a valid turn."""


def sandbox_dir() -> Path:
    """The model's empty working directory, under the data dir (``TUTOR_DATA``)."""
    return data_dir() / "sandbox"


def isolated_options(
    system_prompt: str,
    *,
    model: str = MODEL,
    structured: bool = True,
    cwd: Path | None = None,
    effort: Effort = "medium",
) -> ClaudeAgentOptions:
    """No user/project settings, tools, hooks, MCP or skills; ``structured``: a turn."""
    cwd = cwd or sandbox_dir()
    cwd.mkdir(parents=True, exist_ok=True)
    return ClaudeAgentOptions(
        model=model,
        system_prompt=system_prompt,
        tools=[],
        allowed_tools=[],
        setting_sources=[],
        strict_mcp_config=True,
        mcp_servers={},
        cwd=cwd,
        include_hook_events=True,
        output_format=(
            {"type": "json_schema", "schema": TURN_SCHEMA} if structured else None
        ),
        effort=effort,
        env={"CLAUDE_CODE_DISABLE_AUTO_MEMORY": "1", "DISABLE_TELEMETRY": "1"},
        extra_args={"disable-slash-commands": None, "no-session-persistence": None},
    )


@dataclass
class Reply:
    """What one model call returned, plus what proves how it was configured."""

    structured: Any
    text: str
    init: dict[str, Any]
    hook_events: int
    cost_usd: float
    trace: list[dict[str, str]] = field(default_factory=list)  # display only


type _Item = tuple[Prompt, asyncio.Future[Reply], Observer | None]


def _collect(client_msgs: list[Any]) -> Reply:
    if (down := outage.detect(client_msgs)) is not None:
        raise down
    structured: Any = None
    init: dict[str, Any] = {}
    text, hooks, cost = "", 0, 0.0
    for msg in client_msgs:
        if isinstance(msg, SystemMessage):
            if msg.subtype == "init":
                init = dict(msg.data)
            elif "hook" in msg.subtype:
                hooks += 1
        elif isinstance(msg, ResultMessage):
            if msg.is_error:
                detail = f"model error: {msg.subtype} {msg.errors} {msg.result}"
                raise SessionError(detail)
            structured = msg.structured_output
            text = msg.result or ""
            cost = msg.total_cost_usd or 0.0
    return Reply(structured, text, init, hooks, cost)


async def _blocks(content: list[dict[str, Any]]) -> AsyncIterator[dict[str, Any]]:
    """One streamed user message carrying content blocks (how images go in)."""
    message = {"role": "user", "content": content}
    yield {"type": "user", "message": message, "parent_tool_use_id": None}


class TutorSession:
    """A multi-turn conversation owned by one background task."""

    def __init__(self, options: ClaudeAgentOptions, timeout: float = 0.0) -> None:
        """Remember the options (stderr watched); nothing spawns until :meth:`ask`."""
        self._stderr = revive.StderrTail(model_fault.watch(options.stderr))
        self._options = replace(options, stderr=self._stderr)
        self._timeout = timeout  # one turn's limit; 0: ``TURN_TIMEOUT``
        self._queue: asyncio.Queue[_Item | None] = asyncio.Queue()
        self._task: asyncio.Task[None] | None = None
        self._inflight: asyncio.Future[Reply] | None = None
        self.last_init: dict[str, Any] = {}
        # Who wrote the last reply: claude, free or local (``weak_model``).
        self.backend = weak_model.CLAUDE
        # CLI processes that ended and failed their callers: each makes the next
        # ask a fresh, amnesic one (one replaced by ``revive`` is not counted).
        self.restarts = 0

    async def ask_raw(self, prompt: Prompt, on_trace: Observer | None = None) -> Reply:
        """Send one user message (text or content blocks); return the raw reply."""
        if self._task is None:
            self._task = asyncio.create_task(self._run())
            self._task.add_done_callback(self._on_exit)
        fut: asyncio.Future[Reply] = asyncio.get_running_loop().create_future()
        await self._queue.put((prompt, fut, on_trace))
        reply = await asyncio.wait_for(fut, self._timeout or TURN_TIMEOUT)
        self.backend = weak_model.FREE if backend_mode.free() else weak_model.CLAUDE
        return reply

    async def ask(
        self, prompt: Prompt, on_trace: Observer | None = None
    ) -> tuple[TutorTurn, Reply]:
        """Send one message and validate the structured turn."""
        reply = await self.ask_raw(prompt, on_trace)
        raw = reply.structured
        if raw is None:
            try:
                raw = json.loads(reply.text)
            except json.JSONDecodeError as err:
                said = reply.text[:200]
                msg = f"{model_fault.NO_OUTPUT_MARK}; text was: {said!r}"
                raise SessionError(msg) from err
        try:
            return TutorTurn.from_json(raw), reply
        except TurnError as err:
            raise SessionError(str(err)) from err

    async def close(self) -> None:
        """Stop the background task and the CLI process."""
        if (task := self._task) is not None:
            if not task.done():
                await self._queue.put(None)
            # wait(), not await: a task that died is reported by _on_exit,
            # and closing must not re-raise that failure.
            await asyncio.wait({task})
            if self._task is task:
                self._task = None

    async def _run(self) -> None:
        """Own the CLI process; serve queued prompts until the close sentinel.

        A process gone before a prompt reached it is replaced, once per turn
        (``revive``). Nothing else is caught: whatever ends the process (failed
        start, death, an SDK error) ends this task; :meth:`_on_exit` fails the
        waiting callers.
        """
        memory = revive.Memory()
        unsent: _Item | None = None
        while True:
            async with ClaudeSDKClient(self._options) as client:
                if unsent is not None:
                    await self._serve(client, unsent, memory)
                    self._inflight = None
                unsent = await self._until_gone(client, memory)
            if unsent is None:
                return

    async def _until_gone(
        self, client: ClaudeSDKClient, memory: revive.Memory
    ) -> _Item | None:
        """Serve prompts; the one the CLI was gone for, or None once closed."""
        while (item := await self._queue.get()) is not None:
            self._inflight = item[1]
            try:
                await self._serve(client, item, memory)
            except CLIConnectionError as err:  # raised by the write: nothing sent
                _logger.warning(
                    "model process gone before the turn: %r; stderr: %s; "
                    "sending it once more to a fresh one",
                    err,
                    self._stderr.take(),
                )
                memory.lost = True
                return item
            self._inflight = None
        return None

    def _on_exit(self, task: asyncio.Task[None]) -> None:
        """The process is gone: fail its callers now, not at the turn timeout.

        :attr:`restarts` counts up first, so a failed caller re-primes the
        fresh, amnesic process the next ask starts. An API outage is recorded.
        """
        if self._task is task:
            self._task = None
            self.restarts += 1
        waiting = [self._inflight] if self._inflight is not None else []
        self._inflight = None
        while not self._queue.empty():
            item = self._queue.get_nowait()
            if item is not None:
                waiting.append(item[1])
        if task.cancelled():
            _logger.error("model task cancelled; cancelling %d callers", len(waiting))
            err: BaseException | None = None
        else:
            err = outage.from_exit(task.exception())
            if err is None:
                if not waiting:
                    return  # a clean close with nobody waiting
                err = SessionError("the model session closed before replying")
            _logger.error(
                "model process ended: %r; stderr: %s; failing %d",
                err,
                self._stderr.take(),
                len(waiting),
            )
            model_fault.MONITOR.failed(err)
        for fut in waiting:
            settle(fut, err)

    async def _serve(
        self, client: ClaudeSDKClient, item: _Item, memory: revive.Memory
    ) -> None:
        """One model call; a failed turn is relayed and the process kept.

        Only an error result or an outage (retried once) is caught: the turn
        was read whole, the stream is clean. Anything else ends :meth:`_run`.
        """
        prompt, fut, on_trace = item
        sent = memory.lead(prompt)
        try:
            reply = await outage.retrying(lambda: _once(client, sent, on_trace))
        except (SessionError, outage.ClaudeUnavailableError) as err:
            _logger.warning("model turn failed; relayed to the caller: %s", err)
            model_fault.MONITOR.failed(err)
            settle(fut, err)
            return
        model_fault.MONITOR.succeeded()
        said = json.dumps(reply.structured) if reply.structured else reply.text
        memory.answered(prompt, said)
        if reply.init:
            self.last_init = reply.init
        if not fut.done():  # the caller may have timed out meanwhile
            fut.set_result(reply)


async def _once(
    client: ClaudeSDKClient, prompt: Prompt, on_trace: Observer | None = None
) -> Reply:
    """Send ``prompt``, read the whole turn (each try: fresh blocks, fresh trace)."""
    await client.query(prompt if isinstance(prompt, str) else _blocks(prompt))
    msgs, steps = await read_turn(client.receive_response(), on_trace)
    return replace(_collect(msgs), trace=steps)
