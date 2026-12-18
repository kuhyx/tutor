# The local model set too high a bar on `2026-12-18`

Claude hit its `rate_limit` at eight in the day on `2026-12-18`.
The local model then ran four `sessions` on two cards.

The user flagged nine of its turns, ids 8 to 16 in `feedback.jsonl`.

## The model made these faults

- It failed right answers that did not use the words of the card.
- It asked him to say a line it wrote, word for word.
- It once banned the word `podkatalog`.
- It made him use a word it chose, like `zawarty`.
- It put the next try of a failed check in `questions`.
- So the app had no live check, and `normalise` dropped his pass.
- `normalise` dropped a pass after two fails the same way.
- A local turn could not end a card, so he had to tap done.
- It sent `Here is a check.` on turns with no check.
- It wrote bad words in his tongue, like `pomyślnij`.

Old rule 5 of `ADDENDUM` made it ask for each part of the back.
Its first line told the model to grade like a strict tutor.
Those last words beat the main prompt, which grades the sense.

## The code now does this

- `ADDENDUM` has eight rules, and they lean to a pass.
- Claude checks each card that a weak model ends.
- So the weak model does not have the last word on a pass.
- The model must not make him use the words of the card.
- It must not ban a word.
- It asks a failed check once more in `check`.
- On a pass it says so and asks no more.
- It writes short lines in the tongue of the card.
- `late_pass` keeps a pass when a check on the card failed first.
- `CheckState.failed` counts those fails for each card.
- `ends_on_pass` sets `card_done` on a weak pass, but not on a tap.
- `finish` marks a card the local model ends as `unchecked`.
- `normalise` puts the grade in place of a lone `Here is a check.`

The local model writes the bad words, so rule 8 helps just a bit.
