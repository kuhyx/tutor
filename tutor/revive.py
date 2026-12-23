# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""What a fresh CLI process needs when the old one was gone before a prompt.

The ``claude`` CLI can end between two turns (killed, or an exit of its own).
The SDK notices at the next write (``CLIConnectionError: Cannot write to
terminated process``), before anything was sent, so ``TutorSession`` can send
that prompt again, once, to a fresh process without asking anything twice. The
fresh process knows nothing: :class:`Memory` holds what the old one was told
and answered, and leads the prompt with it. It also keeps the end of the CLI's
stderr, which the SDK's errors leave out, for the log.
"""

from __future__ import annotations

from collections import deque
from dataclasses import dataclass, field
from typing import TYPE_CHECKING, Final

if TYPE_CHECKING:
    from collections.abc import Callable

    from tutor.session import Prompt

IMAGE_NOTE: Final = "[an image was attached here]"
HEAD: Final = (
    "[app] The process that held this conversation ended, so you are a fresh "
    "one. Below is everything it was sent and answered, oldest first. Carry on "
    "from its last answer: do not greet again or re-ask what was answered. The "
    "newest message follows the transcript."
)
_STDERR_LINES: Final = 20


def as_text(prompt: Prompt) -> str:
    """A prompt as plain text: an image block becomes :data:`IMAGE_NOTE`."""
    if isinstance(prompt, str):
        return prompt
    parts = [
        str(b.get("text", "")) if b.get("type") == "text" else IMAGE_NOTE
        for b in prompt
    ]
    return "\n\n".join(p for p in parts if p)


@dataclass
class Memory:
    """One conversation as text, for the process that has to take it over."""

    turns: list[tuple[str, str]] = field(default_factory=list)
    lost: bool = False  # the process that held ``turns`` is gone

    def answered(self, prompt: Prompt, reply: str) -> None:
        """The live process answered ``prompt``: it holds the conversation now."""
        self.turns.append((as_text(prompt), reply))
        self.lost = False

    def lead(self, prompt: Prompt) -> Prompt:
        """``prompt``, led by the conversation when its process was lost."""
        if not self.lost or not self.turns:
            return prompt
        said = "\n\n".join(f"SENT:\n{p}\n\nYOU:\n{r}" for p, r in self.turns)
        recap = f"{HEAD}\n<transcript>\n{said}\n</transcript>\n\n"
        if isinstance(prompt, str):
            return recap + prompt
        return [{"type": "text", "text": recap}, *prompt]


class StderrTail:
    """The CLI's last stderr lines; each line also goes on to ``chained``."""

    def __init__(self, chained: Callable[[str], None]) -> None:
        """Pass this object as the SDK's ``stderr`` callback."""
        self._chained = chained
        self._lines: deque[str] = deque(maxlen=_STDERR_LINES)

    def __call__(self, line: str) -> None:
        """One line of the CLI's stderr."""
        self._lines.append(line.rstrip())
        self._chained(line)

    def take(self) -> str:
        """The lines kept so far, for one log entry; the next process starts empty."""
        text = "\n".join(self._lines)
        self._lines.clear()
        return text or "(none)"
