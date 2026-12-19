# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The evening gate's widgets: a quota bar and two controls, no words (textgate).

Numerals and BMP pictograms only (Tk 8.6 can crash on colour emoji). Tokens come
from ``gatelock.LockConfig``; sizes scale with output height (4K is not phone-sized).
"""

from __future__ import annotations

from dataclasses import dataclass
import logging
import tkinter as tk
from typing import TYPE_CHECKING, Final

import gatelock

from tutor import gate_bar

if TYPE_CHECKING:
    from collections.abc import Callable

    from tutor.gate_state import Progress

OPEN: Final = "↗"
END: Final = "✕"
BACK: Final = "↩"
WARN: Final = "⚠"
_BASE_HEIGHT: Final = 1080  # the height the token scale is authored for
_STRIP_TICK_MS: Final = 1000
_STRIP_BAR_WIDTH: Final = 240  # at 1080p; the strip is one row this long
_STRIP_BAR_HEIGHT: Final = 16
_logger: Final = logging.getLogger(__name__)


@dataclass(frozen=True)
class Controls:
    """What the two controls do."""

    primary: Callable[[], None]
    end: Callable[[], None] | None  # None: the day gate, no way out but the credit


@dataclass(frozen=True)
class Size:
    """A surface's pixel size."""

    width: int
    height: int

    @property
    def scale(self) -> float:
        """1.0 up to 1080p, larger above it (2.0 on 4K)."""
        return max(1.0, self.height / _BASE_HEIGHT)


def _control(
    parent: tk.Misc,
    config: gatelock.LockConfig,
    mark: str,
    command: Callable[[], None],
    look: tuple[gatelock.ButtonVariant, float],
) -> tk.Button:
    """A glyph button from the shared palette, enlarged for the output."""
    button: tk.Button = gatelock.make_button(
        parent, config, mark, command, gatelock.ButtonStyle(variant=look[0])
    )
    button.configure(
        font=config.font("display", bold=True, scale=look[1]),
        padx=int(36 * look[1]),
        pady=int(18 * look[1]),
    )
    return button


class Panel:
    """The lock surface's content: minutes/quota, the bar, open and end."""

    def __init__(
        self,
        parent: tk.Misc,
        config: gatelock.LockConfig,
        size: Size,
        *,
        on_open: Callable[[], None],
        on_end: Callable[[], None] | None,
    ) -> None:
        """Build the panel centred in ``parent``."""
        self._config = config
        palette, scale = config.palette, size.scale
        self.frame = tk.Frame(parent, bg=palette.bg)
        self.frame.pack(fill="both", expand=True)
        inner = tk.Frame(self.frame, bg=palette.bg)
        inner.place(relx=0.5, rely=0.5, anchor="center")
        self.count = tk.Label(
            inner,
            bg=palette.bg,
            fg=palette.fg,
            font=config.font("display", bold=True, scale=scale * 1.5),
        )
        self.count.pack(pady=config.space("lg"))
        self.quota_bar = tk.Canvas(
            inner,
            width=int(size.width * 0.5),
            height=int(36 * scale),
            bg=palette.bg,
            highlightthickness=0,
        )
        self.quota_bar.pack(pady=config.space("lg"))
        row = tk.Frame(inner, bg=palette.bg)
        row.pack(pady=config.space("xl"))
        pad = config.space("lg")
        self.open_button = _control(row, config, OPEN, on_open, look=("primary", scale))
        self.open_button.pack(side="left", padx=pad)
        self.end_button: tk.Button | None = None
        if on_end is not None:  # the day gate has no end control
            self.end_button = _control(row, config, END, on_end, look=("danger", scale))
            self.end_button.pack(side="left", padx=pad)
        self.warn = tk.Label(
            inner,
            bg=palette.bg,
            fg=palette.warning,
            font=config.font("title", scale=scale),
        )
        self.warn.pack()

    def update(self, progress: Progress | None) -> None:
        """Repaint from ``progress``; ``None`` = could not check (warning mark)."""
        gate_bar.draw_bar(self.quota_bar, self._config, progress)
        if progress is None:
            self.count.configure(text="")
            self.set_warning(show=True)
            return
        self.count.configure(text=f"{progress.minutes}/{progress.quota}")
        self.set_warning(show=False)

    def set_warning(self, *, show: bool) -> None:
        """Show or clear the warning mark."""
        self.warn.configure(text=WARN if show else "")


class Strip:
    """The small always-on-top window that stays while the lock is stood down."""

    def __init__(
        self,
        window: tk.Toplevel,
        quota_bar: tk.Canvas,
        config: gatelock.LockConfig,
        buttons: tuple[tk.Button, tk.Button | None],
    ) -> None:
        """Wrap an already-built strip window; ``buttons`` = (back, end or None)."""
        self.window = window
        self.back_button, self.end_button = buttons
        self.quota_bar = quota_bar
        self._config = config
        self._job: str | None = None
        self._destroyed = False

    def update(self, progress: Progress | None) -> None:
        """Repaint the bar."""
        if not self._destroyed:
            gate_bar.draw_bar(self.quota_bar, self._config, progress)

    def lift_tick(self) -> None:
        """Stay on top: nothing else re-lifts while the recovery loop is stopped."""
        if self._destroyed:
            return
        try:
            self.window.lift()
        except tk.TclError:
            _logger.warning("the strip could not be lifted", exc_info=True)

    def schedule(self) -> None:
        """Re-lift every second until destroyed."""

        def run() -> None:
            self.lift_tick()
            if not self._destroyed:
                self._job = self.window.after(_STRIP_TICK_MS, run)

        self._job = self.window.after(_STRIP_TICK_MS, run)

    def destroy(self) -> None:
        """Cancel the tick and tear the window down. Idempotent."""
        if self._destroyed:
            return
        self._destroyed = True
        try:
            if self._job is not None:
                self.window.after_cancel(self._job)
            self.window.destroy()
        except tk.TclError:
            _logger.warning("the strip could not be destroyed", exc_info=True)


def _place_top_right(
    window: tk.Toplevel, config: gatelock.LockConfig, rect: gatelock.OutputRect
) -> None:
    """Map ``window`` at the top-right of ``rect``, sized by its contents."""
    window.update_idletasks()
    inset = config.space("md")
    x = rect.x + rect.width - window.winfo_reqwidth() - inset
    window.geometry(f"+{x}+{rect.y + inset}")
    window.deiconify()
    window.lift()
    window.attributes("-topmost", 1)


def _strip_buttons(
    row: tk.Frame, config: gatelock.LockConfig, controls: Controls, scale: float
) -> tuple[tk.Button, tk.Button | None]:
    """The strip's back control and its end control (None on the day gate)."""
    marks = [(BACK, controls.primary, "primary")]
    if controls.end is not None:
        marks.append((END, controls.end, "danger"))
    buttons: list[tk.Button] = []
    for mark, command, variant in marks:
        button = _control(row, config, mark, command, look=(variant, scale))
        button.configure(
            font=config.font("title", bold=True, scale=scale),
            padx=int(12 * scale),
            pady=int(2 * scale),
        )
        button.pack(side="left", padx=(config.space("sm"), 0))
        buttons.append(button)
    return buttons[0], buttons[1] if len(buttons) > 1 else None


def build_strip(
    root: tk.Misc,
    config: gatelock.LockConfig,
    rect: gatelock.OutputRect,
    progress: Progress | None,
    controls: Controls,
) -> Strip:
    """Create the strip at the top-right of ``rect`` (the primary output).

    One short row (bar, back, end), sized by its contents: it sits over the
    tutor window's own top bar, so it must not reach down into the page
    (2026-12-15: a 560x180 strip with display-size buttons hid the question).
    """
    scale = Size(rect.width, rect.height).scale
    palette = config.palette
    window = tk.Toplevel(root)
    window.withdraw()  # override-redirect only takes effect while unmapped
    window.overrideredirect(boolean=True)
    window.configure(bg=palette.field_bg)
    pad = config.space("sm")
    row = tk.Frame(window, bg=palette.field_bg)
    row.pack(padx=pad, pady=pad)
    quota_bar = tk.Canvas(
        row,
        width=int(_STRIP_BAR_WIDTH * scale),
        height=int(_STRIP_BAR_HEIGHT * scale),
        bg=palette.field_bg,
        highlightthickness=0,
    )
    quota_bar.pack(side="left", padx=(0, pad))
    buttons = _strip_buttons(row, config, controls, scale)
    _place_top_right(window, config, rect)
    strip = Strip(window, quota_bar, config, buttons)
    strip.update(progress)
    strip.schedule()
    return strip
