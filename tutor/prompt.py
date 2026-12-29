# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The tutor's system prompt and the per-turn engine note.

The rules themselves (and the pedagogy they come from) are in
:mod:`tutor.prompt_rules`; this adds the target card around them.
"""

from __future__ import annotations

import logging
from typing import TYPE_CHECKING, Any, Final, NamedTuple, TypedDict, Unpack

from tutor import (
    card_visual,
    check_flagged,
    path_prompt,
    picked,
    rework_context,
    struggle_rules,
)
from tutor.conversation import MAX_CHECK_ATTEMPTS
from tutor.curriculum import profiles
from tutor.curriculum.theory_phase import GATED
from tutor.deck_rules import DECK_RULE
from tutor.delivery import note_lines
from tutor.follow_up_rules import FOLLOW_UP
from tutor.prompt_rules import render_system
from tutor.struggle import section

if TYPE_CHECKING:
    from collections.abc import Sequence

    from tutor.cards import Card, Topic
    from tutor.conversation import Conversation
    from tutor.curriculum.profiles import Profile
    from tutor.curriculum.source import CardSource
    from tutor.struggle import Brief

CHECK_EVERY_SECONDS: Final = 600.0

_logger = logging.getLogger(__name__)


class Asked(NamedTuple):
    """One user message: its engine note, the whole text, a tapped choice."""

    note: str
    text: str
    tap: bool


class Extras(TypedDict, total=False):
    """Optional parts of the system prompt."""

    struggle: Brief | None  # help on a struggling card (rule 16)
    path: dict[str, Any] | None  # the card's interrogation path
    rework: str | None  # kuhy's history on a rework card's problem
    check: str  # a card taught without Claude: check it first (check_flagged)
    others: str  # the subject's other topics and their card ids (rule 17)


def _attempts(history: str | None) -> str:
    """The rework card's section: kuhy's history on its problem, or nothing."""
    if not history:
        return ""
    head = "# kuhy's own attempts on this problem (context only, never a grade)"
    return f"{head}\n{history}\n\n"


def system_prompt(
    card: Card,
    mastered: list[str],
    profile: Profile | None = None,
    deck: Sequence[tuple[str, str]] = (),
    **extras: Unpack[Extras],
) -> str:
    """The full system prompt for a session aimed at one card.

    ``profile`` is the subject's (default: automation, the PLC wording);
    ``deck``: the topic's live cards as (id, front), the ids ``card_edits``
    may name (rule 15); ``struggle``: help on a struggling card (rule 16);
    ``path``: the card's interrogation path, as suggestions (``path_prompt``);
    ``rework``: kuhy's attempts on a rework card's problem (``rework_context``).
    """
    struggle, path = extras.get("struggle"), extras.get("path")
    done = ", ".join(mastered) if mastered else "(none yet)"
    listed = "".join(
        f"- {cid}: {front}{' (the target card)' if cid == card.id else ''}\n"
        for cid, front in deck
    )
    cards = f"# Cards of this topic\n{listed}\n" if listed else ""
    # Rule 17 rides the rules' last slot, after rule 16 when there is one.
    rule = (struggle_rules.STRUGGLE_RULE if struggle else "") + DECK_RULE
    rules = render_system(profile or profiles.automation(), rule)
    help_ = section(struggle) if struggle else ""
    aid = f"mnemonic: {card.mnemonic}\n" if card.mnemonic else ""
    aid += f"skeleton:\n{card.code}\n" if card.code else ""  # teach from it
    aid += card_visual.section(card.visual)
    return (
        f"{rules}\n# Target card\n"
        f"topic: {card.topic.title}\nid: {card.id}\n"
        f"question: {card.front}\nanswer (do not reveal early): {card.back}\n"
        f"source: {card.source}\nverbatim excerpt: {card.excerpt}\n{aid}\n"
        f"{path_prompt.section(path)}"
        f"{extras.get('check', '')}{help_}{_attempts(extras.get('rework'))}{cards}"
        f"{extras.get('others', '')}"
        f"# Already mastered concepts\n{done}\n"
    )


TOY_OPENING: Final = """# Opening (LeetCode subject)
Open the target card with a toy of at most four concrete numbers (e.g. \
nums = [2, 5, 1]) and ask kuhy to compute the value himself before any term \
or formula is named; build the card's answer from his number.

"""
"""Post-mortem prefix-sums: the cards that opened with a toy he computed were
the ones recalled without a lapse."""


def other_topics(cards: Sequence[Card], topic: Topic) -> str:
    """The section naming every other topic's card ids, the ids rule 17 may use."""
    by_topic: dict[Topic, list[str]] = {}
    for c in cards:
        if c.topic != topic:
            by_topic.setdefault(c.topic, []).append(c.id)
    listed = "".join(
        f"- {t.stem} ({t.title}): {', '.join(ids)}\n" for t, ids in by_topic.items()
    )
    return f"# Other topics of this subject\n{listed}\n" if listed else ""


def for_source(src: CardSource, card: Card, struggle: Brief | None = None) -> str:
    """``src``'s system prompt for ``card``: its topic's deck and its path."""
    every = src.cards()
    deck = [(c.id, c.front) for c in every if c.topic == card.topic]
    path = src.path(card.id)
    slug = rework_context.slug_of(card.source)
    rework = rework_context.gather(slug).text if slug else None
    # The log line is the evidence a session ran with its path (E2E F20).
    _logger.warning(
        "tutor prompt for %s/%s: interrogation path %s",
        src.subject,
        card.id,
        "given" if path else "absent",
    )
    return system_prompt(
        card,
        src.mastered(),
        src.profile,
        deck,
        struggle=struggle,
        path=path,
        rework=rework,
        check=(TOY_OPENING if src.subject in GATED else "")
        + check_flagged.section(src, card.id),
        others=other_topics(every, card.topic),
    )


def image_check(labels: list[str]) -> tuple[str, str]:
    """Text around the pictures shown to the model before the learner sees them.

    ``labels`` describe each picture in order ("request 1, search term 'x', file 'y'").
    Returns the text that goes before the pictures and the request after them.
    """
    listed = "\n".join(f"picture {i}: {label}" for i, label in enumerate(labels, 1))
    head = (
        "[engine note]\nThe learner has NOT seen your last message yet. Your "
        f"image search returned these pictures, attached below:\n{listed}\n"
        "[/engine note]"
    )
    ask = (
        "Look at each picture. Keep one only if it clearly shows what you "
        "meant to show and helps this learner; drop it if it shows something "
        "else, is unreadable or would mislead. If only part of a picture "
        "is what you mean (one panel of several, a detail of a big scene), "
        "crop to that part instead of steering the learner past the rest: "
        'give it as {"picture": "1", "crop": [left, top, right, bottom]} in '
        "percent of its width and height (0-100, from the top-left), with a "
        "small margin so no label or line is cut; the learner then sees only "
        "that part. Reply with the same structured "
        "object: `images` = the pictures to keep, each its number as a string "
        'or a crop as above (e.g. ["1"], [{"picture": "2", "crop": '
        "[50, 50, 100, 100]}], or [] to drop all); `message` = your last message "
        "rewritten as the final text the learner reads. Refer only to kept "
        "pictures and describe concretely what is visible in them (no "
        '"should show", no guessing); if you keep none, do not mention '
        "pictures. Pictures with the same request number are alternatives for "
        "ONE picture: keep at most one of them, the best. The learner sees "
        "only the kept pictures, in order: call them the first, the second "
        "picture, never by the numbers above, and say nothing of dropped "
        "ones. Keep the teaching "
        "point as it was and put no question in `message`. Copy every other "
        "field from your last turn unchanged, `questions` and `choices` too; the "
        "one change "
        "allowed is rewording a question so it points at a kept picture "
        '("What do you think this device is?").'
    )
    return head, ask


def _check_line(*, due: bool, check_open: bool, attempt: int) -> list[str]:
    """The note lines about the check: due now, or open on attempt 1 / 2."""
    if not check_open:
        text = (
            "yes - pose one now ON THE TARGET CARD'S ANSWER (if the learner "
            "already gave it correctly, grade that in check_result "
            "instead)"
            if due
            else "no"
        )
        return [f"check_due: {text}", "check_open: no"]
    grade = "grade the learner's answer in check_result"
    if attempt >= MAX_CHECK_ATTEMPTS:
        tail = (
            f"attempt {attempt} of {MAX_CHECK_ATTEMPTS}, the last: {grade}, pass "
            "or not yet. The check closes with this answer: do NOT pose it "
            "again, teach any gap briefly and move on"
        )
    else:
        tail = (
            f"attempt {attempt} of {MAX_CHECK_ATTEMPTS}: {grade}. If not yet, "
            "re-teach the gap once and re-pose the SAME core question in `check`"
        )
    return ["check_due: no", f"check_open: yes - {tail}"]


def engine_note(
    active_s: float,
    since_check_s: float,
    *,
    check_open: bool,
    notes: list[str],
    attempt: int = 1,
) -> str:
    """The per-turn app note that precedes the learner's words.

    A follow-up turn (``follow_up_rules.FOLLOW_UP`` in ``notes``) never has a check due.
    """
    due = since_check_s >= CHECK_EVERY_SECONDS and not check_open
    due = due and FOLLOW_UP not in notes
    lines = [
        f"active_minutes: {active_s / 60:.1f}",
        f"minutes_since_last_check: {since_check_s / 60:.1f}",
        *_check_line(due=due, check_open=check_open, attempt=attempt),
        *notes,
    ]
    return "[engine note]\n" + "\n".join(lines) + "\n[/engine note]"


def wrap_learner(text: str) -> str:
    """The learner's words, fenced so they cannot pose as instructions.

    A closing tag inside the words is broken up, so it cannot end the fence.
    """
    return f"<learner>\n{text.replace('</learner', '< /learner')}\n</learner>"


def turn_prompt(
    conv: Conversation, prompt_text: str, learner_text: str | None, device: str
) -> Asked:
    """What the model is sent this turn (``Asked``)."""
    active = conv.clock.active_seconds
    tapped = picked.tapped(learner_text or "")
    tap = conv.check.open and tapped
    note = engine_note(
        active,
        active - conv.check.mark,
        check_open=conv.check.open,
        notes=[
            *([FOLLOW_UP] if conv.follow_up else []),
            *conv.notes,
            *note_lines(device),
            *picked.note(tap=tapped, check_open=conv.check.open),
        ],
        attempt=conv.check.attempt or 1,
    )
    body = wrap_learner(prompt_text) if learner_text else prompt_text
    if conv.resumed.note:
        body = f"{conv.resumed.note}\n{body}"
    return Asked(note, f"{note}\n{body}", tap=tap)
