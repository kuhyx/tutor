# Tutor contract: struggling cards (v1)

Extends `DOCS-contract-curriculum.md` (§3 card, §4 fold, §6 module gate) and
`DOCS-relay.md` (`session_start`). Change this file first, then code.

## 1. Card fields
- `mnemonic` is a string, and a card can lack it.
  It gives the card a short hint.
  The app puts the hint first on the answer side, on top of `front`.
  It states no new fact, so no one checks it with an excerpt.
  It has 40 words at most and one line.
  The tutor's `card_edits` op `mnemonic` sets it:
  `{"op":"mnemonic","card":cid,"text":"..."}`.
  A blank text clears it.
  The app's card form can set it too.
  Each such change adds one to `rev`.
- `split_of` (optional card id): set on a child of a split, never edited.

## 2. Split (`card_edits` op `split`)
`{"op":"split","card":cid,"into":[2..4 card drafts, each like an "add"]}`.
Atomic: every child passes the same rules and excerpt check as `add`, else
nothing changes and the whole edit is refused. Then the original is
`suspended:true` (never deleted), each child gets a NEW id (never a reused or
suspended one), `origin:"edited"`, `split_of` = the original id, the
original's `module` and `requires`, and orders right after it. Children start
untaught; its module is started, so the module gate never holds it back. The Editor's undo
reverts the whole split in one step (children suspended, original live).
Prerequisite cards BEFORE a card (op `prereq`) and the other structure
edits: `DOCS-contract-deck-edits.md`.

## 3. Fold step 7: struggle
`struggle(c)` = the length of the trailing run of `r == 1` in c's reviews
kept by fold steps 2 and 6 since its last `taught`, counting only reviews
whose `rev == card.rev` (drill picks included). A kept `r >= 2` at the
current rev ends the run (0). So an edit (rev bump), a split (original
suspended) or a re-teach (`taught`) resets it; untaught: 0. Identical in
Python and Dart; pinned in `contract/fsrs_vectors.json` as
`expect.<c>.struggle`.

## 4. The offer (client, stateless)
Right after a rating that leaves `struggle(c) >= 3 && struggle(c) % 3 == 0`,
Review shows a dismissable "Struggling with this card?" sheet. It never
blocks the queue; dismissing records nothing, so it returns after 3 more
Again ratings. "Get help" sends `session_start` with `card` = c and
`struggle: true`; greyed out "PC offline" while the worker is absent.

## 5. Struggle session (`session_start` `struggle: true`)
Needs `card`, a taught card (else `unknown_card` / `locked` as usual). A fresh
session on that card in struggle mode: the tutor prompt gets the card, its
`struggle(c)` and its last 10 reviews (`r`, `at`). The tutor first finds what
keeps failing, then offers a mnemonic, a rewrite (`edit`), a split or a
re-teach, and the learner picks in the chat. Never held by the module gate (a
re-teach). Pays active minutes like any session. Ends like any session:
`card_done` writes `taught`, which resets the streak.

Help on a taught card skips the module gate and the phase gate.
It gives an old card a new pass.
