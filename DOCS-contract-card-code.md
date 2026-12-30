# A card's `code` and the whole card must fit one phone page (`v2`)

Extends `DOCS-contract-curriculum.md` §3 (card). Change this file first,
then code.

## §1: A card can hold a code sketch

- `code` (optional string): a code skeleton, for instance the TypeScript
  shape of the LeetCode pattern a card teaches. Review (phone and desktop)
  and the focus check-in show it as selectable monospace code under `back`,
  with no label; a card without it looks as before.
- Its newlines and indentation are kept. Only trailing whitespace is
  dropped. It is never excerpt-checked (it states no fact of its own).
- `code` holds at most `10` lines of at most `40` `chars` each (§2).
  The cap in `records.MAX_CARD_BYTES` counts it too.
  `vet` drafts each new card that breaks a cap once more, or drops it.
  It lists each dropped card in `dropped`.
  The `tutor` sends `edit_refused` for a `card_edit` that is too tall.
  Its text reads `too tall for a phone: code`.
  A `card_edit` past the cap in `bytes` gets `bad_request`.
  Then the `tutor` writes no change.
- `card_edit`: an absent `code` keeps the card's, `""` clears it. A split
  card starts with none.
- A new card gets `code` just when the goal asks for code.
  Then `code` keeps to `10 x 40`, in the tongue that the goal names.
  Else `code` holds `""`.
  The `tutor` keeps the code short.
  It takes short names and puts the head on two lines.
  It shows just the main loop.
  It skips each note that the card does not need.
  When the point needs more, the `tutor` makes two cards.
  The first card sets things up, and the next one shows the main loop.
- The tutor sees it in the card as `skeleton:` and works from it.
- The phone gets it in `subjects/{subj}/cards`, as it gets each card field.
  The PC keeps `paths.json`, and that file never holds the code.
- You can set a `card_style` in `profile.json` (PC only) that asks for code.
  The tutor adds that style to each draft prompt.
  The tutor keeps that code to `10 x 40` too.
- A subject with `"code_check": "lean"` in `profile.json` needs a Lean 4
  proof as each card's `code`.
- `tutor/curriculum/lean_check.py` runs `lean` on each proof.
  The tutor keeps only the cards with a good proof.
- `tutor/curriculum/lean_repl.py` keeps one Lean process up.
  - That process reads `Mathlib` once.
  - It checks one proof at a time, and each check is quick.
  - The tutor stops it after 10 minutes with no proof.
  - Without it, `lean_check` runs `lean` on all the proofs in one file.
  - It needs `leanprover-community/repl` at the same Lean tag.
  - `lake build` makes it in `~/.cache/tutor/lean/repl`.
- The model sees Lean's error and writes the proof again.
- `vet` turns down a proof with `sorry`.
- A PC with no Lean gives the module a `model_failed` error.
- The judge reads the `card_style` too, and so does each new try.
- A `profile.json` can hold a `module_style` table, keyed by module.
  It can set `card_style` and `code_check` for that one module.
  So one math module can get Lean proofs in a subject on code.
- `max_cards` sets the top card count of a module.
  The model then splits each point into small cards.
- `never_name` lists the words that a card may not hold.
  `vet` turns down a card with one of them.
- The tutor in a session reads the `card_style` and each `module_style`.
  The tutor reads them when it edits a card.

## A card can hold a `visual`

- `visual` (optional) holds one `figure` or one `shader`.
  `DOCS-contract-session.md` tells what each of the two holds.

```json
{"side": "back", "figure": {"title": "...", "x": [0, 4], "y": [0, 4], "items": []}}
{"side": "front", "shader": {"title": "...", "source": "..."}}
```

- `side` tells where the app draws it: `front` or `back`.
  - `front` shows it below `front`, and it stays there with the answer.
  - `back` shows it just with the answer, below `back` and `code`.
  - The `tutor` picks `front` just when the `visual` does not tell the answer.
- `tutor/card_visual.py` checks each `visual` before the `tutor` keeps it.
  It turns down a `visual` that has a bad part.
- `card_visual.MAX_BYTES` caps a `figure` at `3000` and a `shader` at `5000`.
  `records.MAX_CARD_BYTES` does not count the `visual`.
- The phone page rule (§2) does not count the `visual`.
  The app gives it the room that the text leaves.
  The app draws it `140` to `320` dp high.
  You scroll the card when the text leaves less than that.
- A `card_edit` with no `visual` keeps the old one.
  An empty `visual` (`""`) clears it.
  The parts of a `split` get no `visual`.
- The tutor puts a `visual` on a card with the `visual` op of `card_edits`.
  The op takes the `figure` or `shader` of the same turn.
  Its `text` holds `back`, `front`, or `none` to clear it.
- The tutor sees the `visual` in the card as `drawing:`.
- `python -m tutor draw-cards` makes a `visual` for each card with no `visual`.
  `tutor/curriculum/draw_prompt.py` tells the model what to draw.
  A card on light or `3D` gets a `shader` that draws the real thing.
  Each other card gets a `figure`.
  It takes the cards that you did not end first.
  It keeps each `rev`. So it keeps your flags and your dates.
- `tutor-draw.timer` makes a `visual` for each new card.
  It asks for each card one time only.
  It does not bring back a `visual` that you clear.
  We keep the list of these cards in `draw-cards-asked.json`.

## A card can hold math

- `$...$` marks math in a line, and `$$...$$` marks math on its own line.
- The app draws that math in all text from the tutor or a card.
  It draws math in a chat, a card front and the plan.
  `app/lib/widgets/math_spans.dart` draws it.
- It draws the rest of the text as before.
- The app keeps text in the code font as it is.
- The app keeps the text of a tool call as it is.
- The prompts tell the model to put math in `$...$`, not in plain text.
  The card drafts, the session tutor and the card fit all get this rule.
- The app keeps the `$` in `$5` or `a $ b` as text.
- `\$` gives a plain `$`.
- The app shows math it cannot read as the raw text.

## §2: A phone page must show each card

The phone must show each card and its answer on one page.
The `tutor` checks this rule for each card, from each source.
So it checks a draft, a `split`, a `redraft` and a `card_edit`.
It checks the SQL cards, `migrate` and the repo deck too.
`tutor/card_fit.py` checks it on the server.
`cards._validate`, `card_rules.as_card`, `check_set` and `CardRec.fits()` call it.
The app's `Editor` checks the same sums before Save.
We keep that check in `app/lib/editor/card_rules.dart`.
Both pass the tests in `contract/card_fit.json`.
The app's `Review` screen lays out each card just as below.

### The phone sets the room (`dp`, `360 x 640`, `text scale 1.0`)

| part | value |
|---|---|
| status bar | hidden |
| Android nav bar | 48, kept |
| answer bar (answer side, the taller one) | 64: one 48 row + 12 earlier-grade marker strip + 4 |
| Review body padding | 8 left and right, 4 top and bottom |
| card inner padding | 12 on every side |
| content width | 360 - 16 - 24 = **320** |
| content height | 640 - 48 - 64 - 8 - 24 = **496** |
| budget | floor(496 x 0.85) = **421** (a 15% margin) |

The page shows the answer side from the top down.
Each field with text gets the gap from the last row above it.
The app puts the `mnemonic` on top of the `front`.
The `mnemonic` has its gap of 8 at its foot.
A blank field takes no room and no gap.

| field | style | line height | chars per line | gap before |
|---|---|---|---|---|
| `front` | titleLarge | 28 | 28 | - |
| `back` | bodyLarge | 24 | 38 | 16 (the divider) |
| `code` | monospace, never wraps | 16 | 40 exactly | 8 |
| `mnemonic` | bodyMedium | 20 | 44 | 8 |
| `excerpt` | bodyMedium, shown in quotes (+2 chars) | 20 | 44 | 12 |
| `source` | one line: its host only | 20 | - | 4 |

### The sums give each card its height

- The sums split a text field at each `\n` into parts.
  Each part wraps word by word.
  The next word joins the line while the line still has room for it.
  The line adds one space in front of it.
  A long word takes `ceil(len / cpl)` lines of its own.
  A blank part takes one line.
  Each line of a field adds the line height of that field.
- The `excerpt` gets a `"` at each end, so the quotes add two `chars`.
- The sums count math the way the app draws it (`math_parts`).
  The sums treat a `$...$` run as one word.
  The sums give each command in it one `char`.
  The sums give a style command like `\frac` or `\mathbf` no `char`.
  The sums skip each `{`, `}`, `^`, `_`, `&` and blank.
  So the sums turn `\frac{a}{b}` into `ab`.
  The sums give a `$$...$$` run two lines.
  The sums wrap the text on each side of it on its own.
  The sums keep `$5` and `\$` as plain text.
- `code` first drops the blank end of the field, then breaks at each `\n`.
  A tab takes four `chars` and shows as four blanks.
  Each line adds 16, and the box adds 16 more (8 on top, 8 at the foot).
- The card's height adds up its fields and their gaps.
  A card must keep its `code` in `10 x 40`.
  Its sum must not pass `421`.
  Each height comes in twos, so a card takes `420` at most.

### The check names the field that breaks the rule

The text reads just `too tall for a phone: <field>`.
If `code` has more than `10 x 40`, the text names `code`.
Else the text names the field with the most height.
For a tie, it names the one that comes first in the table.
`card_edit` sends the text back as the `edit_refused` note.
Then it writes no change and asks for no new draft.
A `cards.CardError` from deck files or `check_set` lists it as one line.

### The prompts give each field a size that fits

The draft and fix prompts list a size for each field, in `chars`.
The prompts count math the way the sums count it.
The front gets 70, the back gets 120, and `code` gets six lines.
The `mnemonic` gets 36, and the `excerpt` gets 70.
A card with no `code` may give its back 220.
Ten lines of `code` leave its back just 30.
A test fills each field to its size with words of 2 to 10 `chars`.
The test needs 99 in 100 of those cards to fit.

### These parts of the code check the rule

- `cards.load_deck` checks each card in a deck file.
- A write checks each card that it makes or edits.
  `check_set(..., changed)` checks them for `card_edit`, `split` and `prereq`.
  It checks them for `restore`, the `redraft` swap and the SQL cards too.
  `migrate` checks each live card, and so does the deck `export`.
  A read skips the rule.
  A write never turns down a card that it did not touch.
- New cards, `redraft` (`vet`) and `split` (`card_split.refit`) get two more tries.
  The model gets a tall card back with the text.
  It gets at most two tries.
  Then the `tutor` drops the card and logs a note.
  A `split` needs two parts, or it fails.
- `python -m tutor fit-cards` makes new drafts of old cards that break the rule.
  It takes `--subject S`, `--dry-run` and `--data DIR`.
  We keep its code in `tutor/curriculum/fit_cards.py`.
  First it saves a copy of each `cards.json` in `backups/fit-cards-<time>/`.
  Then it sends each too-tall live card down the `redraft` path.
  It writes the card back in its old place.
  The card keeps its `id` and its `schedule`.
  It adds one to its `rev`.
  When the point can't fit on one card, it splits the card.
  A next run finds no card to fix.

### The drill page has its own check

A drill shows the front of a card and two to four options.
Each option shows the back of a card.
So a drill has its own page check in `tutor/drill_fit.py`.
That check takes the same sums and the same margin.

- The `360 x 640` phone gives the drill `532` `dp`.
  We get it from `640 - 48 - 2 x 4 - 48 - 4`.
  It takes off the bar at the foot, the pad and the head row.
  The head row holds the pill, the mark, the time and the sync.
  The drill gets a budget of `floor(532 x 0.85) = 452` `dp`.
- A card holds the front, with 12 `dp` of pad.
  It takes 31 `dp` and 28 `chars` a line.
- Each option takes `8 + max(48, lines x 20 + 2 x 8)` `dp`.
  Its text fits 38 `chars` a line: 14 `dp` text, 20 `dp` lines, 288 `dp` wide.
- `distractors.options_for` adds the next close back while the drill still fits.
- `Drill.next` asks the first due card (of the first 20) that fits.
  That card needs at least one wrong option.
  If no card fits, it asks the first due card.
- After a pick, the page keeps the right option, the `excerpt` and the `source`.
  Last, it shows a Next button of 48 `dp`.
  That is the card's own answer side, so the card's budget holds it.
- The app never splits a drill on more than one page.
  Past the budget, the app makes the text small, down to `0.8x`.
  If that fails, the drill scrolls its own box, just as `Review` does.
- `contract/card_fit.json` holds the drill with the most height as `drill`.
  `drill_layout_test.dart` shows it at `360 x 640` on one page.
