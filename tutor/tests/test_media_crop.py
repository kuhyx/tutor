# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Crops the tutor picks in its picture check, from reply to RTDB node."""

from __future__ import annotations

from typing import TYPE_CHECKING, Any

import pytest

from tutor import crop
from tutor.models import TutorTurn, image_requests
from tutor.relay import media_out
from tutor.tests._fakes import turn
from tutor.tests._media_support import DRAFT, live, log, picture, run
from tutor.tests.test_models import raw_turn

if TYPE_CHECKING:
    from pathlib import Path

BOTTOM_RIGHT = (0.5, 0.5, 1.0, 1.0)


def test_box_turns_percent_into_fractions() -> None:
    assert crop.box([50, 50, 100, 100], 100.0) == BOTTOM_RIGHT
    assert crop.box((0, 0, 33.333, 50), 100.0) == (0.0, 0.0, 0.3333, 0.5)
    assert crop.box([0.5, 0.5, 1, 1], 1.0) == BOTTOM_RIGHT


@pytest.mark.parametrize(
    "raw",
    [
        None,
        "50,50,100,100",
        [50, 50, 100],
        [50, 50, 100, 100, 0],
        [50, "50", 100, 100],
        [True, 0, 50, 50],
        [60, 0, 50, 50],  # right of left
        [0, 60, 50, 50],  # bottom above top
        [-5, 0, 50, 50],
        [0, 0, 50, 101],
        [0, 0, 5, 50],  # a sliver
        [0, 0, 100, 100],  # the whole picture
        [1, 0, 100, 99],  # all but a hair: whole too
    ],
)
def test_box_refuses_what_is_not_a_sound_part(raw: object) -> None:
    assert crop.box(raw, 100.0) is None


def test_requested_reads_kept_crops_by_number() -> None:
    raw = [
        "1",
        {"picture": "picture 2", "crop": [50, 50, 100, 100]},
        {"picture": "3", "crop": [0, 0, 100, 100]},  # whole: no crop
        {"picture": "2", "crop": [0, 0, 50, 50]},  # first one wins
        {"terms": ["relay"]},
        "junk",
    ]
    assert crop.requested(raw) == {"2": BOTTOM_RIGHT}
    assert crop.requested(None) == {}


def test_a_cropped_keep_still_counts_as_kept() -> None:
    raw = ["1", {"picture": "2", "crop": [50, 50, 100, 100]}]
    assert image_requests(raw) == (("1",), ("2",))
    parsed = TutorTurn.from_json(raw_turn(images=raw))
    assert parsed.images == (("1",), ("2",))
    assert parsed.crops == {"2": BOTTOM_RIGHT}
    assert TutorTurn.from_json(raw_turn()).crops == {}


def test_the_kept_picture_ships_with_its_crop(
    tmp_path: Path, commons: dict[str, Any]
) -> None:
    commons.update(
        {"attention": picture("attention", "Attn"), "rack": picture("rack", "Rack")}
    )
    reply = turn(
        "The first picture shows self-attention.",
        images=(("1",), ("2",)),
        crops={"1": BOTTOM_RIGHT},
    )
    where = live(tmp_path, reply)
    message = run(where, turn(DRAFT, images=(("attention",), ("rack",))))
    first, second = message["images"]
    assert first["title"] == "Attn"
    assert first["crop"] == list(BOTTOM_RIGHT)
    assert "crop" not in second
    assert "image shown cropped as you asked for 'attention': Attn" in where.conv.notes
    assert "image shown for 'rack': Rack" in where.conv.notes
    assert '"cropped": ["Attn"]' in log(where)


def test_a_crop_on_a_dropped_picture_goes_nowhere(
    tmp_path: Path, commons: dict[str, Any]
) -> None:
    commons.update({"attention": picture("attention", "Attn")})
    reply = turn("No picture.", images=(), crops={"1": BOTTOM_RIGHT})
    where = live(tmp_path, reply)
    message = run(where, turn(DRAFT, images=(("attention",),)))
    assert message["images"] == []


def test_the_rtdb_node_carries_only_a_sound_crop() -> None:
    base = {
        "title": "Attn.png",
        "author": "A",
        "licence": "CC BY-SA 4.0",
        "page_url": "https://commons.wikimedia.org/wiki/File:Attn.png",
        "url": "https://upload.wikimedia.org/x/800px-Attn.png",
    }
    node = media_out.image({**base, "crop": [0.5, 0.5, 1, 1]}, lambda _p: None)
    assert node["crop"] == list(BOTTOM_RIGHT)
    for bad in ([0.5, 0.5, 2, 1], "x", [50, 50, 100, 100], None):
        node = media_out.image({**base, "crop": bad}, lambda _p: None)
        assert "crop" not in node
    assert "crop" not in media_out.image(base, lambda _p: None)
