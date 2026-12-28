# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A turn's GLSL shader goes to the page as plain text, capped and checked."""

from __future__ import annotations

import pytest

from tutor import media, models, resume, shader

SOURCE = "void main() {\n  gl_FragColor = vec4(1.0);\n}"
TURN = {
    "message": "Look below.",
    "questions": [],
    "low_effort": False,
    "check": None,
    "check_result": None,
    "images": [],
    "diagram": None,
    "concepts_mastered": [],
    "card_done": False,
}


def test_a_shader_reaches_the_page_and_survives_a_resume() -> None:
    raw = {**TURN, "shader": {"title": " A  white\nsquare ", "source": SOURCE}}
    shown = {"title": "A white square", "source": SOURCE}
    turn = models.TutorTurn.from_json(raw)
    assert turn.shader == shown
    assert media.page_message(turn)["shader"] == shown
    assert resume._ui(raw)["shader"] == shown


@pytest.mark.parametrize(
    "raw",
    [
        None,
        "void main() {}",
        {"title": "x"},
        {"title": "x", "source": 3},
        {"title": "x", "source": " \n"},
        {"title": "x", "source": "/" * (shader.MAX_SOURCE + 1)},
    ],
)
def test_an_unusable_shader_is_left_out_and_the_turn_stands(raw: object) -> None:
    turn = models.TutorTurn.from_json({**TURN, "shader": raw})
    assert turn.shader is None
    assert "shader" not in media.page_message(turn)


def test_a_reply_without_the_field_still_parses() -> None:
    assert models.TutorTurn.from_json(TURN).shader is None


def test_newlines_escaped_twice_are_newlines() -> None:
    found = shader.clean({"title": None, "source": "void main() {\\n}\0"})
    assert found == {"title": "", "source": "void main() {\n}"}
