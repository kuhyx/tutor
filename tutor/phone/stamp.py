# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The monotonic time beside every transcript line the phone writes.

The PC pays no gap longer than the monotonic one, and nothing across two
boot ids, so a moved wall clock buys no minutes.
"""

from __future__ import annotations

import logging
from pathlib import Path
import time
from typing import TYPE_CHECKING, Any, Final
import uuid

if TYPE_CHECKING:
    from collections.abc import Callable

BOOT_ID: Final = Path("/proc/sys/kernel/random/boot_id")
_logger = logging.getLogger(__name__)


def stamper(source: Path = BOOT_ID) -> Callable[[], dict[str, Any]]:
    """``mono`` (s since boot, sleep included) and ``boot`` for each line."""
    try:
        boot = source.read_text(encoding="ascii").strip()
    except OSError as err:  # then one id for this start of the server
        _logger.warning("no boot id, using one of this start: %s", err)
        boot = ""
    boot = boot or str(uuid.uuid4())
    return lambda: {"mono": time.clock_gettime(time.CLOCK_BOOTTIME), "boot": boot}
