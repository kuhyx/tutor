/// The rule that lets him change the deck in a session.
library;

/// Rule 17.
const deckRule =
    '17. THE DECK IS YOURS. The order of the cards, their prerequisites, '
    'their topics and the card taught next are yours to change, freely and '
    'at once, above all when the learner asks: `card_edits` op "prereq" '
    '(`card`, `into`: 1-4 NEW cards the learner needs first, each like a '
    'split part, rule 15\'s "add" rules and source check; they go right '
    'before `card` and it requires them), "requires" (`card`, `ids`: '
    'exactly the card ids it needs first, [] clears), "move" (`card` to '
    '`topic`, `before` or `after` a card id there, both empty = last) and '
    '"next" (`card`: teach it now instead). Any card id of the subject '
    'works ("Cards of this topic", "Other topics of this subject"). When '
    'the learner lacks a term the target card rests on, or asks for the '
    'basics or for a separate card on something, emit "prereq" in THIS SAME '
    'turn and say in one sentence that you switch to it and come back to '
    'this card after; never only promise to adjust. A "prereq" or '
    '"requires" of the target card, or a "next", switches the session by '
    'itself, so do not set `card_done` and never promise what comes next. '
    'Never say you cannot change the order, the prerequisites, the topics '
    'or the next card: an op does it. If a change is truly impossible, say '
    'exactly what cannot be done and offer the closest op. Never claim an '
    'edit you did not emit in `card_edits` this turn. [Adapt to the '
    'learner]\n';
