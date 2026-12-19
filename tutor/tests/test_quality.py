# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The card rules' code checks, on the cards kuhy flagged or kept failing."""

from __future__ import annotations

import pytest

from tutor.curriculum import quality


def _rules(
    front: str, back: str, mnemonic: str = "", *, hard: bool = False
) -> set[str]:
    return {p.rule for p in quality.problems(front, back, mnemonic, hard=hard)}


@pytest.mark.parametrize(
    "front",
    [
        "Czym jest serwer nazw (name server) i co przechowuje?",
        "Czym jest DMARC i na czym się opiera?",
        "Jakie są trzy polityki DMARC i co robi p=reject?",
        (
            "What happens to information outside the context window, and how can it "
            "still be supplied?"
        ),
        "What range does cosine similarity take, and what do +1, 0 and -1 mean?",
        "What three phases make up the S-curve, and which defines the startup?",
        "What is a vector? Why does it matter?",
    ],
)
def test_two_questions_in_one_card(front: str) -> None:
    assert quality.ONE_QUESTION in _rules(front, "An answer.")


@pytest.mark.parametrize(
    "front",
    [
        "What does a name server store?",
        "Co przechowuje serwer nazw?",
        "Which record maps a name to an IPv4 address and nothing else?",
    ],
)
def test_one_question_passes(front: str) -> None:
    assert _rules(front, "An answer.") == set()


@pytest.mark.parametrize(
    ("front", "back"),
    [
        ("Jak hosting WWW zwykle udostępnia harmonogram zadań?", "Przez panel."),
        ("How is cron offered?", "Usually through the hosting panel."),
        ("How is cron offered?", "In most cases through a panel."),
    ],
)
def test_hedged_card(front: str, back: str) -> None:
    assert quality.HEDGED in _rules(front, back)


def test_abbreviation_card_needs_a_mnemonic() -> None:
    front, back = "What does DKIM stand for?", "DomainKeys Identified Mail."
    assert _rules(front, back) == {quality.ABBREVIATION}
    assert _rules(front, back, "Domain Keys Identify Mail: DKIM signs it.") == set()
    assert quality.ABBREVIATION in _rules("Co oznacza skrót DKIM?", back)


def test_a_formula_card_answers_with_a_formula() -> None:
    front = "How do you calculate the length of a vector?"
    assert _rules(front, "Take the dot product with itself, then the root.") == {
        quality.FORMULA
    }
    assert _rules(front, "|v| = √(v·v)") == set()
    assert _rules("Jaki jest wzór na długość wektora?", "|v| = sqrt(v·v)") == set()


def test_a_hard_card_needs_a_mnemonic() -> None:
    front, back = "Where is the DKIM public key?", "In a TXT record in DNS."
    assert _rules(front, back, hard=True) == {quality.MNEMONIC}
    assert _rules(front, back, "TXT = the text of the key", hard=True) == set()


def test_how_often_and_computers_are_not_flagged() -> None:
    assert _rules("How often does a coil write its variable?", "Every scan.") == set()
    assert _rules("Jak często działa cron?", "Co minutę.") == set()
    assert _rules("Why is a desktop computer no PLC?", "It is not rugged.") == set()


def test_counts_and_text() -> None:
    found = quality.problems("A? B?", "Usually so.", "")
    assert quality.counts([found, []]) == {
        **dict.fromkeys(quality.RULE_IDS, 0),
        quality.ONE_QUESTION: 1,
        quality.HEDGED: 1,
    }
    assert all(rule in quality.RULES for rule in quality.RULE_IDS)
    assert quality.describe(found).startswith("one_question:")


# product-and-design-taste (2026-11/12): the seven list cards ("which three
# traits ...") drew 8 Again in 23 reviews (35%), the rest 9%; kuhy's flag on
# one: "create 4 questions in total, 1 per item, then the list".
@pytest.mark.parametrize(
    "front",
    [
        "Which three traits do the very best startup ideas have in common?",
        "What two components make up a startup idea?",
        "In which three ways does being good help a startup?",
        "What are Goedecke's four basic principles of playing politics?",
        "What are the two main arguments of the reduce callback?",
        "Jakie trzy polityki może ogłosić domena w DMARC?",
    ],
)
def test_a_list_card_needs_its_item_cards_first(front: str) -> None:
    rules = quality.problems(front, "A, b and c.", requires=[])
    assert [p.rule for p in rules] == [quality.LIST]
    assert "one card per item" in rules[0].why
    assert quality.problems(front, "A, b and c.", requires=["item-a"]) == []
    assert _rules(front, "A, b and c.") == set()  # requires unknown: not checked


@pytest.mark.parametrize(
    "front",
    [
        "Which of the two sort orders was applied?",
        "What does the two-pointer scan do first?",
        "What does two do?",
        "Why does 5% weekly growth give 12.6x a year?",
    ],
)
def test_one_answer_fronts_are_no_list(front: str) -> None:
    assert quality.problems(front, "One thing.", requires=[]) == []


# Asked for the source's own words, 4 cards drew 5 Again in 14 reviews.
@pytest.mark.parametrize(
    "front",
    [
        "What question does the essay say to ask yourself to test an idea?",
        "Which question does the author recommend asking to spot such ideas?",
        "In two words, what does it take to be a good founder?",
        "What is the author's one-line answer to how a startup avoids dying?",
    ],
)
def test_a_card_never_asks_for_the_sources_exact_words(front: str) -> None:
    rules = quality.problems(front, "An answer.")
    assert [p.rule for p in rules] == [quality.WORDING]
    assert "asks for the source's words" in rules[0].why


def test_a_question_as_the_answer_is_not_exact_wording() -> None:
    front = "What question decides whether a startup is default alive?"
    assert _rules(front, "Does it reach profit on the money it has left?") == set()


def test_the_judge_rules_on_all_but_the_list_rule() -> None:
    assert quality.LIST not in quality.JUDGED
    assert set(quality.JUDGED) | {quality.LIST} == set(quality.RULE_IDS)


# Feedback #17 (2026-12-19, positive): the cron cards taught by two concrete
# lines and one concrete answer each. The rule reaches drafter, judge, tutor.
def test_concrete_cases_rule_reaches_drafter_judge_and_tutor() -> None:
    from tutor.curriculum import draft_prompt, profiles
    from tutor.prompt_rules import render_system

    assert quality.CONCRETE in quality.JUDGED
    for text in (quality.RULES, draft_prompt.system(12)):
        assert "`concrete_cases`" in text
        assert "ONE concrete answer" in text
        assert "Many simple cards beat one broad card" in text
    tutor = render_system(profiles.generated("cron", {"domain": "Linux"}))
    assert "series of small concrete cases" in tutor
