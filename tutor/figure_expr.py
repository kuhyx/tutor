# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The small math language of a figure's curves and moving points.

``sin(2*pi*x)``, ``pow(x, k)``, ``x^2``: numbers, names, ``+ - * / ^`` and the
functions in :data:`FUNCTIONS` (GLSL's own, so a shader's formula can be
plotted as it stands). The text is the model's, so nothing here evaluates it as
code. The app has the same parser (``app/lib/figure/figure_expr.dart``); both
are held to ``contract/figure_expr_vectors.json``.
"""

from __future__ import annotations

from collections.abc import Callable, Mapping, Set as AbstractSet
import logging
import math
import re
from typing import Final

MAX_CHARS: Final = 200
MAX_DEPTH: Final = 40
CONSTANTS: Final[Mapping[str, float]] = {"pi": math.pi, "tau": math.tau, "e": math.e}
_TOKEN: Final = re.compile(
    r"\s*(?:(\d+\.?\d*(?:[eE][+-]?\d+)?|\.\d+(?:[eE][+-]?\d+)?)"
    r"|([A-Za-z_]\w*)|(\*\*|[-+*/^(),]))",
    re.ASCII,
)
_logger = logging.getLogger(__name__)

Env = Mapping[str, float]
Expr = Callable[[Env], float]


class ExprError(ValueError):
    """The text is not an expression; the message goes back to the tutor."""


def _clamp(x: float, low: float, high: float) -> float:
    return min(max(x, low), high)


def _smoothstep(low: float, high: float, x: float) -> float:
    t = _clamp((x - low) / (high - low), 0.0, 1.0)
    return t * t * (3 - 2 * t)


FUNCTIONS: Final[Mapping[str, tuple[int, Callable[..., float]]]] = {
    "sin": (1, math.sin),
    "cos": (1, math.cos),
    "tan": (1, math.tan),
    "asin": (1, math.asin),
    "acos": (1, math.acos),
    "atan": (1, math.atan),
    "atan2": (2, math.atan2),
    "sqrt": (1, math.sqrt),
    "abs": (1, abs),
    "exp": (1, math.exp),
    "log": (1, math.log),
    "log2": (1, math.log2),
    "floor": (1, math.floor),
    "ceil": (1, math.ceil),
    "fract": (1, lambda x: x - math.floor(x)),
    "sign": (1, lambda x: float((x > 0) - (x < 0))),
    "pow": (2, math.pow),
    "min": (2, min),
    "max": (2, max),
    "mod": (2, lambda x, y: x - y * math.floor(x / y)),
    "step": (2, lambda edge, x: float(x >= edge)),
    "clamp": (3, _clamp),
    "mix": (3, lambda a, b, t: a * (1 - t) + b * t),
    "smoothstep": (3, _smoothstep),
}
_BINARY: Final[Mapping[str, Callable[[float, float], float]]] = {
    "+": lambda a, b: a + b,
    "-": lambda a, b: a - b,
    "*": lambda a, b: a * b,
    "/": lambda a, b: a / b,
    "^": math.pow,
}


def _tokens(text: str) -> list[str]:
    found, at, end = [], 0, len(text.rstrip())
    while at < end:
        match = _TOKEN.match(text, at)
        if match is None:
            msg = f"unexpected {text[at:].strip()[:1]!r} in {text!r}"
            raise ExprError(msg)
        found.append(match.group().strip().replace("**", "^"))
        at = match.end()
    return found


class _Parser:
    """Recursive descent: sum > product > sign > power > atom."""

    def __init__(self, text: str, names: AbstractSet[str]) -> None:
        self.text, self.names = text, names
        self.left, self.depth = _tokens(text)[::-1], 0

    def fail(self, why: str) -> ExprError:
        return ExprError(f"{why} in {self.text!r}")

    def next_is(self, *wanted: str) -> bool:
        return bool(self.left) and self.left[-1] in wanted

    def take(self, wanted: str) -> None:
        if not self.next_is(wanted):
            raise self.fail(f"missing {wanted!r}")
        self.left.pop()

    def chain(self, ops: tuple[str, ...], part: Callable[[], Expr]) -> Expr:
        out = part()
        while self.next_is(*ops):
            out = _call(_BINARY[self.left.pop()], out, part())
        return out

    def total(self) -> Expr:
        self.depth += 1
        if self.depth > MAX_DEPTH:
            raise self.fail("too deeply nested")
        out = self.chain(("+", "-"), lambda: self.chain(("*", "/"), self.signed))
        self.depth -= 1
        return out

    def signed(self) -> Expr:
        flip = False
        while self.next_is("+", "-"):
            flip ^= self.left.pop() == "-"
        base = self.atom()
        if self.next_is("^"):  # binds tighter than the sign: -x^2 is -(x^2)
            self.left.pop()
            base = _call(math.pow, base, self.signed())
        return _call(lambda a: -a, base) if flip else base

    def atom(self) -> Expr:
        if not self.left:
            raise self.fail("something is missing at the end")
        token = self.left.pop()
        if token == "(":
            inside = self.total()
            self.take(")")
            return inside
        if token[0].isdigit() or token[0] == ".":
            value = float(token)
            return lambda _env: value
        if token in FUNCTIONS:
            return self.call(token)
        if token in self.names:
            return lambda env: env[token]
        if token in CONSTANTS:
            return lambda _env: CONSTANTS[token]
        raise self.fail(f"unknown {token!r}")

    def call(self, name: str) -> Expr:
        count, run = FUNCTIONS[name]
        self.take("(")
        args = [self.total()]
        while self.next_is(","):
            self.left.pop()
            args.append(self.total())
        self.take(")")
        if len(args) != count:
            raise self.fail(f"{name} takes {count} value(s)")
        return _call(run, *args)


def _call(run: Callable[..., float], *args: Expr) -> Expr:
    return lambda env: run(*(arg(env) for arg in args))


def parse(text: str, names: AbstractSet[str] = frozenset()) -> Expr:
    """``text`` as a function of ``names``; NaN where it has no real value."""
    if len(text) > MAX_CHARS:
        msg = f"an expression has at most {MAX_CHARS} characters"
        raise ExprError(msg)
    parser = _Parser(text, names)
    run = parser.total()
    if parser.left:
        raise parser.fail(f"unexpected {parser.left[-1]!r}")

    def value(env: Env) -> float:
        try:
            found = float(run(env))
        except (ValueError, ZeroDivisionError, OverflowError) as err:  # 1/0, log(-1)
            _logger.warning("%r has no value at %s: %s", text, dict(env), err)
            return math.nan
        return found if math.isfinite(found) else math.nan

    return value
