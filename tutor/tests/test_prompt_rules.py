# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Rule wording pinned by live failures, rendered for every kind of profile.

2026-10-17: the tutor wrote "Masz już opanowane m.in. DNS, rekord A i CNAME"
and then asked what CNAME does, four cards in a row. Rule 1 asked about
every key term and rule 8 allowed a recall question per mastered concept.
"""

from __future__ import annotations

import re

import pytest

from tutor import prompt, research
from tutor.cards import Card, Topic
from tutor.curriculum import profiles
from tutor.prompt import system_prompt

CARD = Card(
    id="dns-cname-chain",
    front="What does a CNAME pointing at another CNAME do?",
    back="The resolver follows the chain to the final A record.",
    source="https://example.org/dns",
    excerpt="the resolver follows the chain",
    topic=Topic(stem="dns", title="DNS", prefixes=("dns",)),
)
HEADING = "Already mastered concepts"
PROFILES = pytest.mark.parametrize(
    "profile",
    [profiles.automation(), profiles.generated("car", {"domain": "cars"})],
    ids=["automation", "generated"],
)


def _rule(text: str, number: int) -> str:
    """Rule ``number`` of the rendered prompt, on one line."""
    found = re.search(
        rf"^{number}\. (.*?)(?=^\d+\. |^# )", text, re.MULTILINE | re.DOTALL
    )
    assert found is not None
    return " ".join(found[1].split())


@PROFILES
def test_diagnosis_skips_mastered_terms(profile: profiles.Profile) -> None:
    text = system_prompt(CARD, ["dns", "cname"], profile)
    assert f"# {HEADING}\ndns, cname\n" in text  # the list the rules name
    rule = _rule(text, 1)
    assert f'NOT listed under "{HEADING}"' in rule
    assert "every key term is already mastered" in rule
    assert "new relation the card adds" in rule


@PROFILES
def test_resume_never_re_asks_a_mastered_concept(profile: profiles.Profile) -> None:
    rule = _rule(system_prompt(CARD, ["cname"], profile), 8)
    assert f'"{HEADING}"' in rule
    assert "never re-ask what a mastered concept is or does" in rule
    assert "build on it" in rule
    assert "only if the target needs it" not in rule


@PROFILES
def test_style_counts_only_unmastered_terms(profile: profiles.Profile) -> None:
    assert "one per unmastered term" in _rule(system_prompt(CARD, [], profile), 10)


# 2026-10-17: one box asked two things at once ("how does X differ from Y?
# what happens when Y changes?"), so one answer field had to carry both.
@PROFILES
def test_style_asks_one_thing_per_question(profile: profiles.Profile) -> None:
    rule = _rule(system_prompt(CARD, [], profile), 10)
    assert "Each `questions` entry asks exactly ONE thing" in rule
    assert "never two questions in one entry" in rule
    assert '"X and Y"' in rule


# 2026-10-17: the tutor may fix the deck itself (kuhy): on the learner's
# criticism and on its own initiative, applied at once with a chat notice.
@PROFILES
def test_card_edits_rule(profile: profiles.Profile) -> None:
    text = system_prompt(CARD, [], profile)
    rule = _rule(text, 15)
    assert "`card_edits`" in rule
    for op in ('"edit"', '"add"', '"remove"'):
        assert op in rule
    assert "on your own initiative" in rule
    assert '`card` is an id from "Cards of this topic"' in rule
    assert "the app quotes" in rule
    assert "`quote`: the words you expect in that sentence" in rule
    assert "next engine note" in rule
    assert "ends this session" in rule
    assert "from the card's next session" in rule
    assert "`card_edits` (usually [], rule 15)" in text.split("# Output", 1)[1]


# 2026-10-17 sandbox: after removing the card the tutor said "the next card
# opens in a moment" while none was left. The app shows what comes next.
@PROFILES
def test_card_removal_promises_nothing(profile: profiles.Profile) -> None:
    rule = _rule(system_prompt(CARD, [], profile), 15)
    assert "confirm the removal only" in rule
    assert "never promise what comes next" in rule
    assert "and opens the next card" not in rule


# 2026-10-17 sandbox, real model: one "?" but two asks: "na co CNAME może
# wskazywać..., a na co nie może? Jeśli masz przypuszczenie, napisz też,
# dlaczego" and "...a czego nie można? Uzasadnij."
@PROFILES
def test_style_bans_compound_and_tacked_on_why(profile: profiles.Profile) -> None:
    rule = _rule(system_prompt(CARD, [], profile), 10)
    assert '"X, a Y?"' in rule
    assert "no tacked-on" in rule
    for tail in ('"and why?"', '"uzasadnij"', '"dlaczego"', '"explain why"'):
        assert tail in rule
    assert "in a LATER turn" in rule
    assert "Bad:" in rule
    assert "Good:" in rule


# 2026-10-19 (session 20261019-121906-b807): "HTTPS is a secure version of
# HTTP, secured by the TLS standard" failed twice; the tutor said the parts
# were given earlier in the session "but are missing from this answer".
@PROFILES
def test_check_grades_against_the_whole_session(profile: profiles.Profile) -> None:
    rule = _rule(system_prompt(CARD, [], profile), 5)
    assert "grade the answer together with what the learner already said" in rule
    assert "never fail an answer for leaving out what they said before" in rule
    assert "grade the meaning, not the wording" in rule
    assert "a definition that states the difference answers" in rule
    assert "naming the card's mechanism" in rule
    assert "Fail only a missing or wrong core idea" in rule


# 2026-10-20 (kuhy): the tutor may research beyond the card instead of being
# confined to it; the card's source stays the authority for the card.
@PROFILES
def test_grounding_lets_the_tutor_research(profile: profiles.Profile) -> None:
    rule = _rule(system_prompt(CARD, [], profile), 9)
    assert "authority for what the card says" in rule
    assert profile.slots["specifics"] in rule
    assert profile.slots["textbook"] in rule
    assert "general knowledge" in rule
    for tool in ("WebSearch", "WebFetch", "Bash", "Task"):
        assert tool in rule
    # Only tools it has: none of the blocked account-wide ones, no "every".
    assert "every Claude Code tool" not in rule
    for blocked in research.BLOCKED_TOOLS:
        assert blocked not in rule
    assert "whenever you are unsure" in rule
    assert "inline markdown link" in rule
    assert "never silently contradict" in rule
    assert "disposable sandbox" in rule
    assert f"{research.RESEARCH_SECONDS} seconds" in rule
    assert "Do not invent numbers or standards." in rule


@PROFILES
def test_card_edits_may_swap_the_source(profile: profiles.Profile) -> None:
    rule = _rule(system_prompt(CARD, [], profile), 15)
    assert "source and excerpt stay" not in rule
    assert "a new `source`" in rule
    assert "better or newer" in rule


# 2026-10-24 (session 20261024-133854-4498): "Why is MySQL important for our
# WordPress site?" failed twice on "MySQL stores the data and manages access"
# for not saying MySQL is part of LAMP; the learner called it squeezing out
# one phrase. Replay of attempt 2: 2/4 passed on the old rule, 4/4 on this.
@PROFILES
def test_check_answer_is_a_reference_not_a_checklist(
    profile: profiles.Profile,
) -> None:
    rule = _rule(system_prompt(CARD, [], profile), 5)
    assert "a reference, not a checklist" in rule
    assert "passes on any correct core reason" in rule
    assert "never the core idea unless the front asks for it" in rule
    edits = _rule(system_prompt(CARD, [], profile), 15)
    assert "answers exactly what its `front` asks" in edits
    assert "only what its source supports" in edits


# 2026-11-16: the phone app got an "I don't know" button next to Hint. Rule 6
# ("idk": no lecture, no new material) must not swallow it: the tutor teaches
# the missing idea briefly and asks an easier question on the same point.
@PROFILES
def test_dont_know_button_gets_a_short_explanation_and_an_easier_question(
    profile: profiles.Profile,
) -> None:
    text = system_prompt(CARD, [], profile)
    rule = _rule(text, 12)
    assert 'a reply of just "I don\'t know"' in rule
    assert "at most 3 sentences" in rule
    assert "never the target card's answer" in rule
    assert "EASIER question" in rule
    assert "in `questions`" in rule
    assert "`low_effort` false and do not scold" in rule
    assert "If a check is open it is not graded and stays open" in rule
    # Rule 6 points at the exception instead of contradicting it.
    assert 'the "I don\'t know" button (rule 12)' in _rule(text, 6)


# Live 2026-12-06: asked for basic cards on two terms, the tutor said "I'll
# adjust" and edited nothing, then claimed it could not order the deck.
@PROFILES
def test_the_deck_is_the_tutors(profile: profiles.Profile) -> None:
    text = system_prompt(CARD, [], profile)
    rule = _rule(text, 17)
    for op in ('"prereq"', '"requires"', '"move"', '"next"'):
        assert op in rule
    assert "in THIS SAME turn" in rule
    assert "switch to it and come back to this card" in rule
    assert "Never say you cannot change the order" in rule
    assert "say exactly what cannot be done and offer the closest op" in rule
    assert "Never claim an edit you did not emit" in rule
    assert "never promise what comes next" in rule
    assert text.index("17. THE DECK") < text.index("# Output")


def test_other_topics_list_their_card_ids() -> None:
    other = Topic(stem="tls", title="TLS", prefixes=("tls",))
    deck = [
        CARD,
        Card("tls-a", "A?", "A.", CARD.source, CARD.excerpt, other),
        Card("tls-b", "B?", "B.", CARD.source, CARD.excerpt, other),
    ]
    section = prompt.other_topics(deck, CARD.topic)
    assert section == "# Other topics of this subject\n- tls (TLS): tls-a, tls-b\n\n"
    assert prompt.other_topics([CARD], CARD.topic) == ""
    text = system_prompt(CARD, [], others=section)
    assert text.index("# Other topics") < text.index(f"# {HEADING}")
