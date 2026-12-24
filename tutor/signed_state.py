# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The tutor's signed files, from the PC that runs it to the one that does not.

One of two PCs runs the tutor (system-maintenance ``bin/failover.py``). The locks
of the other PC decide from the files of its own data dir, so what kuhy learned
has to get there. Each PC has its own ``/etc/workout-locker/hmac.key``, so a row
of one never verifies on the other. A row is therefore signed again where it
arrives, as leetcode-guard does with its own ledger (``_sync_merge``):

* :func:`export` gives only rows that verify where they were written, without
  their signatures. A row edited by hand stays on its disk.
* :func:`absorb` signs them with this PC's key. The trust is in the channel: ssh
  to the other PC (``tutor/peer.py``), or the failover's encrypted copy.

A copy of a row that the other PC signed may be here already. It is signed in
its place: leetcode-guard answers "cannot check" for a ``module_state.json`` with
an unverified row that no newer one replaces, and a second row of the same time
is not newer.
"""

from __future__ import annotations

import asyncio
import hashlib
import json
import logging
from pathlib import Path
import tempfile
from typing import TYPE_CHECKING, Any, Final

import earned_time
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

from tutor.curriculum import module_state, review_due
from tutor.ledger_io import (
    LedgerError,
    Paths,
    default_paths,
    exclusive,
    read_key,
    read_rows,
    write_rows,
)

if TYPE_CHECKING:
    from starlette.requests import Request

type Row = dict[str, Any]
type State = dict[str, Any]

MODULES: Final = "module_state.json"
MODULES_LOCK: Final = "module_state.lock"
PATH: Final = "/api/signed-state"
_ROWS: Final = ("ledger", "module_state", "review_due")
_logger = logging.getLogger(__name__)


def _key(paths: Paths) -> bytes:
    key = read_key(paths.key_file)
    if key is None:
        msg = "no signing key"
        raise LedgerError(msg)
    return key


def _body(row: Row) -> Row:
    """``row`` without its signature."""
    return {k: v for k, v in row.items() if k != "hmac"}


def _text(row: Row) -> str:
    """What makes two rows the same: all but the signature."""
    return json.dumps(_body(row), sort_keys=True)


def _signed(row: Row, key: bytes) -> Row:
    body = _body(row)
    return {**body, "hmac": str(earned_time.entry_signature(body, key))}


def _verified(path: Path, key: bytes) -> list[Row]:
    return [
        _body(row)
        for row in read_rows(path)
        if isinstance(row, dict) and earned_time.verified(row, key)
    ]


def _held(root: Path) -> object:
    """``module_held.json``, unsigned and only shown; ``None`` when unusable."""
    path = root / module_state.HELD_FILE
    if not path.exists():
        return None
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        _logger.warning("the held cards are left out: %s", exc)
        return None


def export(paths: Paths | None = None, *, since: str = "") -> State:
    """The verified rows of this PC; of the ledger only days from ``since`` on.

    Raises:
        LedgerError: No signing key, or a file that is not a row file.
    """
    where = paths or default_paths()
    key, root = _key(where), where.data_dir
    ledger = _verified(where.ledger, key)
    return {
        "ledger": [row for row in ledger if str(row.get("day", "")) >= since],
        "module_state": _verified(root / MODULES, key),
        "review_due": _verified(root / review_due.FILE, key),
        "held": _held(root),
    }


def stamp(root: Path, since: str) -> str:
    """An ETag that changes when a file does; reads none of them."""
    parts = [since]
    for name in ("ledger.json", MODULES, review_due.FILE, module_state.HELD_FILE):
        path = root / name
        if path.exists():
            stat = path.stat()
            parts.append(f"{name}:{stat.st_mtime_ns}:{stat.st_size}")
    return f'"{hashlib.sha256("|".join(parts).encode()).hexdigest()[:20]}"'


def _merged(rows: list[object], theirs: list[Row], key: bytes) -> list[object]:
    """``rows`` with each of ``theirs`` in it once, signed with this PC's key."""
    wanted = {_text(row): row for row in theirs}
    mine = {id(r) for r in rows if isinstance(r, dict) and earned_time.verified(r, key)}
    have = {_text(r) for r in rows if isinstance(r, dict) and id(r) in mine}
    out: list[object] = []
    for row in rows:
        text = _text(row) if isinstance(row, dict) and id(row) not in mine else ""
        if text not in wanted:
            out.append(row)
        elif text not in have:
            out.append(_signed(wanted[text], key))
            have.add(text)
    return out + [_signed(row, key) for text, row in wanted.items() if text not in have]


def _at(row: object) -> float:
    detail = row.get("detail") if isinstance(row, dict) else None
    at = detail.get("at") if isinstance(detail, dict) else None
    return float(at) if isinstance(at, (int, float)) else 0.0


def _newest_due(rows: list[object], theirs: list[Row], key: bytes) -> list[object]:
    """One row per module, the newest.

    A row that does not verify is dropped: with it the whole file is "cannot
    check", without it only its module.
    """
    best: dict[tuple[str, str], Row] = {}
    mine = [r for r in rows if isinstance(r, dict) and earned_time.verified(r, key)]
    for row in [*mine, *(_signed(r, key) for r in theirs)]:
        detail = row.get("detail")
        if isinstance(detail, dict):
            ref = (str(detail.get("subject")), str(detail.get("module")))
            if ref not in best or _at(row) > _at(best[ref]):
                best[ref] = row
    return list(best.values())


def _write_held(root: Path, held: object) -> None:
    with tempfile.NamedTemporaryFile(
        "w", encoding="utf-8", dir=root, suffix=".tmp", delete=False
    ) as handle:
        json.dump(held, handle, indent=1)
    Path(handle.name).replace(root / module_state.HELD_FILE)


def _checked(state: object) -> State:
    """``state`` if :func:`export` could have made it.

    Raises:
        ValueError: It could not.
    """
    if not isinstance(state, dict) or not all(
        isinstance(state.get(name), list)
        and all(isinstance(row, dict) for row in state[name])
        for name in _ROWS
    ):
        msg = "not a signed state"
        raise ValueError(msg)
    return state


def absorb(state: object, paths: Paths | None = None) -> bool:
    """Take the rows of the other PC in; whether a file changed.

    Raises:
        LedgerError: No signing key, or a file here that is not a row file.
        ValueError: ``state`` is not what :func:`export` returns.
    """
    where, theirs = paths or default_paths(), _checked(state)
    key, root = _key(where), where.data_dir
    changed = False
    with exclusive(where.lock):
        rows = read_rows(where.ledger)
        new = _merged(rows, theirs["ledger"], key)
        if new != rows:
            write_rows(where.ledger, new)
            changed = True
    with exclusive(root / MODULES_LOCK):
        rows = read_rows(root / MODULES)
        # In order of time: of two rows of a module the later one counts.
        new = sorted(_merged(rows, theirs["module_state"], key), key=_at)
        if new != rows:
            write_rows(root / MODULES, new, version=module_state.VERSION)
            changed = True
        held = theirs.get("held")
        if held is not None and held != _held(root):
            _write_held(root, held)
            changed = True
    with exclusive(root / review_due.LOCK):
        rows = read_rows(root / review_due.FILE)
        new = _newest_due(rows, theirs["review_due"], key)
        if new != rows:
            write_rows(root / review_due.FILE, new, version=review_due.VERSION)
            changed = True
    return changed


async def _endpoint(request: Request) -> Response:
    """``GET /api/signed-state?since=<day>``: the rows, 304 when none is new."""
    since, where = request.query_params.get("since", ""), default_paths()
    tag = stamp(where.data_dir, since)
    if request.headers.get("if-none-match") == tag:
        return Response(status_code=304, headers={"ETag": tag})
    try:
        state = await asyncio.to_thread(export, where, since=since)
    except LedgerError as exc:
        _logger.warning("signed state not sent: %s", exc)
        return JSONResponse({"error": str(exc)}, status_code=503)
    return JSONResponse(state, headers={"ETag": tag})


def route() -> Route:
    """The server's route; ``tutor/peer.py`` on the other PC reads it."""
    return Route(PATH, _endpoint)
