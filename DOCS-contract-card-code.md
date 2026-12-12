# Tutor contract: a card's code skeleton (v1)

Extends `DOCS-contract-curriculum.md` §3 (card). Change this file first,
then code.

- `code` (optional string): a code skeleton, for instance the TypeScript
  shape of the LeetCode pattern a card teaches. Review (phone and desktop)
  and the focus check-in show it as selectable monospace code under `back`,
  with no label; a card without it looks as before.
- Its newlines and indentation are kept. Only trailing whitespace is
  dropped. It is never excerpt-checked (it states no fact of its own).
- It counts against the 2000-byte card budget (`records.MAX_CARD_BYTES`);
  each newline costs 2 bytes once JSON-encoded. A drafted card over budget
  is refused by `vet` (repaired or dropped, listed in `dropped`); a
  `card_edit` over budget is `bad_request` and nothing is written.
- `card_edit`: an absent `code` keeps the card's, `""` clears it. A split
  card starts with none.
- A draft gets code only when the goal asks for it, else `""`.
- You can set a `card_style` in `profile.json` (PC only) that asks for code.
  The tutor adds that style to each draft prompt.
- The code has at most 20 lines, in the tongue the goal or style names.
- A subject with `"code_check": "lean"` in `profile.json` needs a Lean 4
  proof as each card's `code`.
- `tutor/curriculum/lean_check.py` runs `lean` on each proof.
  The tutor keeps only the cards with a good proof.
- The model sees Lean's error and writes the proof again.
- `vet` turns down a proof with `sorry`.
- A PC with no Lean gives the module a `model_failed` error.
- The judge reads the `card_style` too, and so does each new try.

## A card can hold math

- `$...$` marks math in a line, and `$$...$$` marks math on its own line.
- The app draws that math (`app/lib/widgets/math_text.dart`).
- It draws the rest of the text as before.
- The app keeps the `$` in `$5` or `a $ b` as text.
- `\$` gives a plain `$`.
- The app shows math it cannot read as the raw text.
