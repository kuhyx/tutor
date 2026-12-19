# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A tapped answer never passes on its own; a right answer is never asked again.

Feedback #1-2 (2026-10-15, "redundant"): after a right answer the tutor asked
for a typed why. A typed right answer now ends the check; a tapped one gets
one fresh case, never "say it in your words".
"""

from __future__ import annotations

import asyncio
import json
from typing import TYPE_CHECKING, Any

from tutor import history, picked
from tutor.engine import Engine
from tutor.models import TutorTurn
from tutor.relay import views
from tutor.store import Store
from tutor.tests._fakes import FakeCredit, FakeSession, ManualClock, turn

if TYPE_CHECKING:
    from pathlib import Path

CARD = "io-24vdc-relay-coil"
OPTIONS = ["24 V DC", "230 V AC", "5 V DC"]
CHECK: dict[str, Any] = {
    "question": "Which coil voltage is typical?",
    "concept": "coil voltage",
    "choices": OPTIONS,
}
PASS = {"passed": True, "feedback": "Right."}
FAIL = {"passed": False, "feedback": "Not yet."}
TAP = "Q1: Which coil voltage is typical?\nA: 24 V DC (picked option)"
TYPED = "Q1: Which coil voltage is typical?\nA: 24 V DC, the usual control supply"
NEW_CASE_TYPED = f"Q1: {picked.NEW_CASE}\nA: a 24 V DC lamp on the same supply"


def raw(**over: Any) -> dict[str, Any]:
    """The model's check turn as it arrives, before repair."""
    found: dict[str, Any] = {
        "message": "Check time.",
        "low_effort": False,
        "questions": [],
        "check": CHECK,
        "check_result": None,
        "images": [],
        "diagram": None,
        "concepts_mastered": [],
        "card_done": False,
    }
    return found | over


def posed() -> TutorTurn:
    """The check turn, through the same repair as a real reply."""
    return TutorTurn.from_json(raw())


def make(tmp_path: Path, *replies: TutorTurn) -> tuple[Engine, FakeSession]:
    fake = FakeSession(posed(), *replies)
    engine = Engine(
        store=Store(tmp_path / "data"),
        now=ManualClock(),
        credit_fn=FakeCredit(),
        session_factory=lambda _prompt: fake,
    )
    asyncio.run(engine.start(CARD))
    return engine, fake


def tutor_log(engine: Engine) -> list[dict[str, Any]]:
    path = engine.store.root / "sessions" / f"{engine.session_id}.jsonl"
    events = [json.loads(line) for line in path.read_text().splitlines()]
    return [e["turn"] for e in events if e["type"] == "tutor"]


def passed_so_far(engine: Engine) -> int:
    conv = engine._conv
    assert conv is not None
    return conv.check.passed


def test_tapped_finds_only_an_answer_line_ending_in_the_marker() -> None:
    assert picked.tapped(TAP)
    assert picked.tapped(f"{TAP}  \n\nComment: hi")
    assert not picked.tapped(TYPED)
    assert not picked.tapped("Comment: (picked option)")
    assert not picked.tapped("A: (picked option) then more")
    assert picked.note(tap=False) == []
    assert picked.note(tap=True) == [picked.NOTE]
    assert picked.note(tap=True, check_open=False) == [picked.NOTE_QUESTION]


def test_the_check_reaches_the_page_typed_without_choices(tmp_path: Path) -> None:
    engine, _ = make(tmp_path)
    check = engine.state()["messages"][-1]["check"]
    assert check["question"] == CHECK["question"]
    assert check["choices"] == []
    assert tutor_log(engine)[0]["check"]["choices"] == []
    # The phone reads it from the relay projection (``check`` is passed whole).
    deck = history.View({c.id: c.front for c in engine.deck}, "", set(), set())
    src = views.Sources(deck, engine.time(), lambda _r: None, lambda _p: None)
    doc = views.build(engine.store.root / "sessions", engine.session_id, src)
    assert doc is not None
    assert doc.msgs["m0001"]["check"] == check


def test_a_bad_check_choice_list_becomes_empty() -> None:
    bad = {**CHECK, "choices": ["a", "a", "b"]}
    assert TutorTurn.from_json(raw(check=bad)).check == {**CHECK, "choices": []}
    assert TutorTurn.from_json(raw(check=None)).check is None


def test_a_tapped_right_answer_is_refused_and_a_new_case_is_asked(
    tmp_path: Path,
) -> None:
    graded = turn(
        "Correct, card done!",
        check_result=PASS,
        concepts_mastered=("coil voltage",),
        card_done=True,
    )
    engine, fake = make(tmp_path, graded, turn("Good.", check_result=PASS))
    state = asyncio.run(engine.reply(TAP, msg_id="m1"))
    assert picked.NOTE in str(fake.prompts[-1])
    last = state["messages"][-1]
    assert last["check_result"] is None
    assert last["check"] == {
        "question": picked.NEW_CASE,
        "concept": "coil voltage",
        "choices": [],
    }
    assert "mastered_new" not in last
    assert not last.get("card_done")
    assert (state["check_open"], state["card_done"]) == (True, False)
    assert engine.source.mastered() == []
    assert passed_so_far(engine) == 0
    logged = tutor_log(engine)[-1]
    assert logged["check_result"] is None
    assert logged["check_result_refused"] == PASS
    assert logged["concepts_refused"] == ["coil voltage"]
    assert (logged["card_done"], logged["card_done_tapped"]) == (False, True)
    # The typed answer to the new case is what passes.
    state = asyncio.run(engine.reply(NEW_CASE_TYPED, msg_id="m2"))
    assert picked.REFUSED in str(fake.prompts[-1])
    assert picked.NOTE not in str(fake.prompts[-1])
    assert state["check_open"] is False
    assert passed_so_far(engine) == 1


def test_the_models_own_new_case_stays_but_loses_its_choices(tmp_path: Path) -> None:
    case = {
        "question": "A sensor needs 24 V DC. Which supply rail do you wire it to?",
        "concept": "coil voltage",
        "choices": OPTIONS,
    }
    engine, fake = make(tmp_path, turn("Right.", check=case))
    state = asyncio.run(engine.reply(TAP, msg_id="m1"))
    assert state["messages"][-1]["check"] == {**case, "choices": []}
    assert state["check_open"] is True
    assert "check_result_refused" not in tutor_log(engine)[-1]
    assert engine._conv is not None
    assert picked.REFUSED not in engine._conv.notes
    assert len(fake.prompts) == 2


def test_an_ungraded_tap_gets_the_new_case(tmp_path: Path) -> None:
    engine, _ = make(tmp_path, turn("Hmm, tell me more."))
    state = asyncio.run(engine.reply(TAP, msg_id="m1"))
    assert state["messages"][-1]["check"]["question"] == picked.NEW_CASE
    assert state["check_open"] is True
    assert "check_result_refused" not in tutor_log(engine)[-1]


def test_a_tapped_wrong_answer_is_graded_like_a_typed_one(tmp_path: Path) -> None:
    retry = turn("Not quite.", check_result=FAIL, check=posed().check)
    engine, _ = make(tmp_path, retry)
    state = asyncio.run(engine.reply(TAP, msg_id="m1"))
    last = state["messages"][-1]
    assert last["check_result"] == FAIL
    assert last["check"]["question"] == CHECK["question"]  # attempt 2
    assert state["check_open"] is True
    assert engine._conv is not None
    assert engine._conv.check.attempt == 2


def test_a_typed_right_answer_passes_as_before(tmp_path: Path) -> None:
    done = turn("Yes.", check_result=PASS, card_done=True)
    engine, fake = make(tmp_path, done)
    state = asyncio.run(engine.reply(TYPED, msg_id="m1"))
    assert picked.NOTE not in str(fake.prompts[-1])
    assert state["messages"][-1]["check_result"] == PASS
    assert (state["check_open"], state["card_done"]) == (False, True)
    assert passed_so_far(engine) == 1


def test_a_tap_with_no_check_open_is_left_alone(tmp_path: Path) -> None:
    graded = turn("Yes.", check_result=PASS, card_done=True)
    engine, fake = make(tmp_path, graded, turn("Done.", card_done=True))
    asyncio.run(engine.reply(TYPED, msg_id="m1"))  # the check passes, closes
    state = asyncio.run(engine.reply(TAP, msg_id="m2"))
    assert picked.NOTE not in str(fake.prompts[-1])
    assert state["card_done"] is True


def test_replay_keeps_the_refusal(tmp_path: Path) -> None:
    graded = turn("Correct!", check_result=PASS, card_done=True)
    engine, _ = make(tmp_path, graded)
    asyncio.run(engine.reply(TAP, msg_id="m1"))
    again = Engine(
        store=engine.store,
        now=ManualClock(),
        credit_fn=FakeCredit(),
        session_factory=lambda _prompt: FakeSession(),
    )
    assert again.resume_latest() is True
    state = again.state()
    assert (state["check_open"], state["card_done"]) == (True, False)
    assert passed_so_far(again) == 0


# The two flagged turns of session 20261015-113259-82f7 (feedback #1 and #2).
FLAGGED_1 = turn(
    "That's right. One short why, typed in your own words.",
    check={
        "question": "Why is Instruction List called low-level and compared to assembly?",
        "concept": "coil voltage",
        "choices": [],
    },
)
FLAGGED_2 = turn(
    "Right, that's Instruction List. Since you picked it from options, I want "
    "to hear it in your words.",
    check={
        "question": "In one sentence, which IEC 61131-3 language is low-level text "
        "resembling assembly, and what makes it low-level?",
        "concept": "coil voltage",
        "choices": [],
    },
)


def test_a_picked_right_answer_gets_one_new_case_never_a_restate(
    tmp_path: Path,
) -> None:
    for i, flagged in enumerate((FLAGGED_1, FLAGGED_2)):
        engine, _ = make(tmp_path / str(i), flagged)
        state = asyncio.run(engine.reply(TAP, msg_id="m1"))
        last = state["messages"][-1]
        assert last["check"] == {
            "question": picked.NEW_CASE,
            "concept": "coil voltage",
            "choices": [],
        }
        assert last["questions"] == []
        shown = f"{last['text']} {last['check']['question']}".lower()
        for phrase in ("own words", "why", "one sentence", "picked", "type it"):
            assert phrase not in shown
        assert state["check_open"] is True
        assert tutor_log(engine)[-1]["check_restate_replaced"] == flagged.check


def test_a_guess_remark_and_a_restate_question_are_cut_after_a_tap(
    tmp_path: Path,
) -> None:
    live = turn(  # 20261219-152934-514e, message 2 (feedback #17's snapshot)
        "Tak, `0 3 * * 6` to dobry wybór. Samo kliknięcie może jednak być "
        "zgadywaniem, więc sprawdźmy uzasadnienie.",
        questions=("Dlaczego `0 3 * 6 *` nie uruchomi skryptu w soboty?",),
        choices=((),),
        check={
            "question": "Co uruchomi `0 3 1 * *`: 1. dnia miesiąca czy w poniedziałki?",
            "concept": "coil voltage",
            "choices": [],
        },
    )
    engine, _ = make(tmp_path, live)
    last = asyncio.run(engine.reply(TAP, msg_id="m1"))["messages"][-1]
    assert last["text"] == "Tak, `0 3 * * 6` to dobry wybór."
    assert last["questions"] == []
    assert last["check"]["question"].startswith("Co uruchomi `0 3 1 * *`")


def test_a_typed_right_answer_ends_the_check_with_no_repeat_ask(
    tmp_path: Path,
) -> None:
    again = {"question": "Say it once more: which voltage?", "concept": "coil voltage"}
    graded = turn(
        "Yes, 24 V DC.",
        check_result=PASS,
        check=again,
        questions=("Why is that the right answer?", "Ready for the next card?"),
        choices=((), ()),
    )
    engine, fake = make(tmp_path, graded, turn("Next."))
    state = asyncio.run(engine.reply(TYPED, msg_id="m1"))
    last = state["messages"][-1]
    assert last["check_result"] == PASS
    assert last["check"] is None
    assert last["questions"] == ["Ready for the next card?"]
    assert state["check_open"] is False
    assert passed_so_far(engine) == 1
    logged = tutor_log(engine)[-1]
    assert logged["check_dropped_on_pass"] == again
    assert logged["questions_dropped"] == ["Why is that the right answer?"]
    asyncio.run(engine.reply("thanks", msg_id="m2"))
    assert picked.DROPPED in str(fake.prompts[-1])


def test_a_typed_pass_with_nothing_more_asked_is_left_alone(tmp_path: Path) -> None:
    engine, fake = make(tmp_path, turn("Yes.", check_result=PASS), turn("Ok."))
    asyncio.run(engine.reply(TYPED, msg_id="m1"))
    assert "check_dropped_on_pass" not in tutor_log(engine)[-1]
    asyncio.run(engine.reply("thanks", msg_id="m2"))
    assert picked.DROPPED not in str(fake.prompts[-1])


def test_a_tap_on_an_ordinary_question_gets_the_move_on_note(tmp_path: Path) -> None:
    engine, fake = make(tmp_path, turn("Yes.", check_result=PASS), turn("Good."))
    asyncio.run(engine.reply(TYPED, msg_id="m1"))  # the check closes
    asyncio.run(engine.reply(TAP, msg_id="m2"))
    assert picked.NOTE_QUESTION in str(fake.prompts[-1])
    assert picked.NOTE not in str(fake.prompts[-1])


def test_restates_reads_english_and_polish_asks() -> None:
    for ask in (
        "Why is that right?",
        "Say it in one sentence.",
        "Type it once more.",
        "Dlaczego jedynka nie oznacza 1. dnia miesiąca?",
        "Powiedz to jak w karcie.",
    ):
        assert picked.restates(ask), ask
    for fresh in (
        "Which entry runs on the 1st of every month: `0 3 1 * *` or `0 3 * * 1`?",
        "Co oznacza szóstka w `0 3 * 6 *`?",
    ):
        assert not picked.restates(fresh), fresh
