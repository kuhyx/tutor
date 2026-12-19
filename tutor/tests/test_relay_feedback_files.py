# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Report attachments: chunked uploads saved beside the log, the upload deleted."""

from __future__ import annotations

import asyncio
import base64
import hashlib
from typing import TYPE_CHECKING, Any

from tutor import feedback
from tutor.relay import feedback_drain, feedback_files
from tutor.tests._fake_rtdb import FakeRtdb
from tutor.tests._fakes import turn
from tutor.tests._relay_support import RIDS, engine, wiring

if TYPE_CHECKING:
    from pathlib import Path

ROOT = "tutor/v1-e2e"
PNG = b"\x89PNG\r\n\x1a\n" + b"\0" * 40
PDF = b"%PDF-1.7\n" + b"x" * 300


def _put(fake: FakeRtdb, upload: str, data: bytes, size: int = 100) -> dict[str, Any]:
    text = base64.b64encode(data).decode()
    parts = [text[i : i + size] for i in range(0, len(text), size)]
    for n, part in enumerate(parts, 1):
        fake.set(f"{ROOT}/uploads/{upload}/c{n:04d}", part)
    return {
        "upload": upload,
        "chunks": len(parts),
        "sha256": hashlib.sha256(data).hexdigest(),
        "mime": "application/octet-stream",
        "name": "x",
    }


def test_a_pasted_image_and_a_pdf_reach_the_log(tmp_path: Path) -> None:
    eng, _ = engine(tmp_path, turn("Q?"))
    fake = FakeRtdb()

    async def go() -> None:
        w = wiring(fake, eng)
        image = {**_put(fake, RIDS[1], PNG), "name": "pasted.png"}
        pdf = {**_put(fake, RIDS[2], PDF), "name": "notes v2.pdf"}
        node = {"text": "", "dev": "d", "route": "/", "files": [image, pdf]}
        fake.set(f"{ROOT}/feedback/{RIDS[0]}", node)
        assert await feedback_drain.drain(w) == 1
        await w.rtdb.aclose()

    asyncio.run(go())
    [stored] = feedback.load()
    assert "category" not in stored or stored["category"] is None
    paths = stored["attachments"]
    assert [p.rsplit("/", 1)[1] for p in paths] == ["1-pasted.png", "2-notes_v2.pdf"]
    with open(paths[0], "rb") as a, open(paths[1], "rb") as b:
        assert (a.read(), b.read()) == (PNG, PDF)
    assert fake.get(f"{ROOT}/uploads") in (None, {})
    assert f"- Attachment: {paths[1]}" in feedback.to_markdown(stored)


def test_bad_attachments_are_left_out(tmp_path: Path) -> None:
    eng, _ = engine(tmp_path)
    fake = FakeRtdb()

    async def go() -> None:
        w = wiring(fake, eng)
        assert await feedback_files.save(w.rtdb, RIDS[0], None) == []
        good = _put(fake, RIDS[1], PDF)
        altered = {**_put(fake, RIDS[2], PDF), "sha256": "0" * 64}
        fake.set(f"{ROOT}/uploads/{RIDS[3]}/c0001", "!!!!")
        not_b64 = {"upload": RIDS[3], "chunks": 1, "sha256": "x"}
        missing = {"upload": RIDS[4], "chunks": 1, "sha256": "x"}
        assert await feedback_files.save(w.rtdb, RIDS[0], [missing]) == []
        fake.set(f"{ROOT}/uploads/{RIDS[5]}/c0001", "QUJD")
        too_many = {"upload": RIDS[5], "chunks": 99, "sha256": "x"}
        fake.set(f"{ROOT}/uploads/{RIDS[6]}/c0001", "")
        empty_chunk = {"upload": RIDS[6], "chunks": 1, "sha256": "x"}
        fake.set(f"{ROOT}/uploads/{RIDS[7]}/c0001", "QUJD")
        unreadable = {"upload": RIDS[7], "chunks": 1, "sha256": "x"}
        fake.fail[("GET", f"/uploads/{RIDS[7]}")] = 500
        files = [
            {**good, "name": "..."},
            "junk",
            {"upload": "not-a-ulid"},
            altered,
            not_b64,
            too_many,
            empty_chunk,
            unreadable,
            missing,  # the ninth: past MAX_FILES, never read
        ]
        saved = await feedback_files.save(w.rtdb, RIDS[0], files)
        assert [p.rsplit("/", 1)[1] for p in saved] == ["1-file"]
        fake.fail[("DELETE", f"/uploads/{RIDS[1]}")] = 500
        again = _put(fake, RIDS[1], PDF)
        assert len(await feedback_files.save(w.rtdb, RIDS[0], [again])) == 1
        await w.rtdb.aclose()

    asyncio.run(go())
