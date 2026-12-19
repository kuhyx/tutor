# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A report's attachments: chunked in ``uploads/{ulid}``, saved beside the log.

The report dialog (2026-12-19) attaches any file: a pasted picture, a picked
PDF, a camera shot. Each rides as base64 chunks in ``uploads/{ulid}`` (as the
focus screenshot does, ``focus_upload``) and the ``feedback/{fid}`` node lists
``files: [{"upload", "chunks", "sha256", "mime", "name"}]``. The drain checks
the sha256, writes ``<data dir>/feedback_files/<fid>/<n>-<name>`` and always
deletes the upload. A file that fails is logged and left out.
"""

from __future__ import annotations

import base64
import binascii
import hashlib
import logging
import re
from typing import TYPE_CHECKING, Any, Final

from tutor.relay.focus_upload import MAX_CHUNK
from tutor.relay.protocol import valid_rid
from tutor.relay.rtdb import RtdbError
from tutor.store import data_dir

if TYPE_CHECKING:
    from pathlib import Path

    from tutor.relay.rtdb import Rtdb

MAX_FILES: Final = 8
MAX_CHUNKS: Final = 16
_UNSAFE: Final = re.compile(r"[^A-Za-z0-9._-]+")
_logger = logging.getLogger(__name__)


def _name(raw: object, n: int) -> str:
    base = _UNSAFE.sub("_", str(raw or "file")).strip("._")[:80] or "file"
    return f"{n}-{base}"


def _bytes(node: object, ref: dict[str, Any]) -> bytes | None:
    count = ref.get("chunks")
    if not isinstance(node, dict) or not isinstance(count, int):
        return None
    if not 0 < count <= MAX_CHUNKS:
        return None
    texts = [node.get(f"c{k:04d}") for k in range(1, count + 1)]
    if not all(isinstance(t, str) and 0 < len(t) <= MAX_CHUNK for t in texts):
        return None
    try:
        joined = "".join(t for t in texts if isinstance(t, str))
        data = base64.b64decode(joined, validate=True)
    except binascii.Error as err:
        _logger.warning("feedback upload %s is not base64: %s", ref["upload"], err)
        return None
    return data if hashlib.sha256(data).hexdigest() == ref.get("sha256") else None


async def save(rtdb: Rtdb, fid: str, files: object) -> list[str]:
    """Save each listed attachment; returns the paths written."""
    if not isinstance(files, list):
        return []
    out: list[str] = []
    folder: Path = data_dir() / "feedback_files" / fid
    for n, ref in enumerate(files[:MAX_FILES], 1):
        upload = ref.get("upload") if isinstance(ref, dict) else None
        if not isinstance(upload, str) or not valid_rid(upload):
            _logger.warning("feedback %s: attachment %d has no upload id", fid, n)
            continue
        try:
            node = await rtdb.get(f"uploads/{upload}")
        except RtdbError as err:
            _logger.warning("feedback %s: upload %s unreadable: %s", fid, upload, err)
            continue
        data = _bytes(node, ref)
        if data is None:
            _logger.warning("feedback %s: upload %s incomplete or altered", fid, upload)
        else:
            folder.mkdir(parents=True, exist_ok=True)
            path = folder / _name(ref.get("name"), n)
            path.write_bytes(data)
            out.append(str(path))
        try:
            await rtdb.delete(f"uploads/{upload}")
        except RtdbError as err:
            _logger.warning("feedback upload %s not deleted: %s", upload, err)
    return out
