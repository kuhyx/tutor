# Tutor contract: the tutor restructures the deck mid-session (v1)

Extends `DOCS-contract-curriculum.md` (§3 card, §6 next-card pick) and
`DOCS-contract-struggle.md` (§2 split). Change this file first, then code.

The tutor controls the deck's structure: which cards a card needs first,
their order, their module and which card the session teaches next. Only
these invariants hold it back (each refusal is `edit_refused` with the
reason, and nothing is written): every new card passes `add`'s rules and the
verbatim excerpt check; ids never change and nothing is deleted (removal =
`suspended`); `requires` name live cards of the subject, never the card
itself, with no cycle and never a card of a LATER module (plan order: that
module only opens once this one is taught, so the pair could never be
taught); each op is atomic under the subject lock. There is no "only in a
struggle session" rule for any of them.

## 1. Ops (`card_edits`, beside `edit` / `add` / `remove` / `mnemonic` / `split`)
Every entry carries every field (`""` / `[]` when unused); new fields:
`ids` (card ids), `before`, `after` (card ids). An empty `card` = the live
card, as before.
- `prereq` `{"card":cid,"into":[1..4 drafts, each like an "add"]}`: new
  cards the learner needs before `cid`. Atomic like a split: every draft
  passes the seven card rules, word limits and excerpt check of `add` (an
  empty `source` = `cid`'s page). Each new card gets a NEW id, `origin:
  "edited"`, `cid`'s `module` and `requires`, the mark `tutor: {"added": ms,
  "prereq_for": cid}` (one `ms` for the whole edit) and orders right BEFORE
  `cid` (`cid` and every later card of the module move down). `cid`'s
  `requires` gains the new ids (appended). `cid` stays live, its text, `rev`
  and taught state untouched.
- `requires` `{"card":cid,"ids":[...]}`: `cid`'s `requires` becomes exactly
  `ids` (`[]` clears it). Mark on `cid`: `"requires_was": {"at": ms,
  "requires": [old]}`.
- `move` `{"card":cid,"topic":module,"before":id,"after":id}`: `cid` goes to
  `topic` (a module id or title, as `add`; `""` = its own module), right
  before `before` or right after `after` (a live card of that module; at most
  one of the two; neither = last). Cards of the target module from that slot
  on move down by one; the old slot stays a gap. Mark on `cid`: `"moved":
  {"at": ms, "module": old, "order": old, "shifted": the first order that
  moved down, or null}`. The plan's `cards` counts follow.
- `next` `{"card":cid}`: teach `cid` next (any card of the subject but the
  live one); see §2.
No op bumps a `rev` (a structure change is not a wording change; a rev bump
would clear flags). Notices (`notice_kinds`): `prereq` "Prerequisites first
(n): <cid's front>", `requires` "Prerequisites set: <front>", `moved` "Card
moved: <front>", `next` "Left for later: <live card's front>".

With `app` `{"text":change,"reason":why}`, the tutor asks to change the app.
This op leaves the deck as it is (new on 2026-12-15).
`tutor/app_change.py` writes it as one `request.app` row.
It puts the row in `$XDG_STATE_HOME/app-errors/tutor-requests.json`.
The row holds the change and the last words you typed.
The board then builds, ships and deploys the change.
No one has to click Start.
Each session gets 3 of these at most.
The chat then shows "App change requested: <change>" (`app_change`).
A test run puts the row just in `$TUTOR_DATA/app_requests.jsonl`.

## 2. The session switch
After the turn's edits, the LAST edit that moves the session decides (any
other edit leaves it on the live card):
- `remove` / `split` of the live card: as before (the next pick, skipping
  it; in a follow-up the session only stops).
- `prereq` of the live card: opens its FIRST new card.
- `requires` of the live card that adds an untaught card: opens the first
  such card (in `ids` order).
- `next`: opens `cid`.
The session ends as Next card does (`next_card` + `stop` in the transcript)
and the new card's session opens at once, its first message carrying the
notices; in a follow-up too (the learner asked for it). The left card is
never marked taught by the switch: after a `prereq` / `requires` switch the
turn's `card_done` is dropped (the card now needs untaught cards); a `next`
keeps an explicit `card_done` of the same turn.
The opened card is an explicit pick (curriculum §6) with one change: the
live card's module counts as started, so the module gate never holds a
switch inside it (it already let the session in), and the retained gate
(`DOCS-contract-retained.md`) never holds the switch (it applies when a
session starts; the fallback next pick is held as any). A card of ANOTHER module
not started yet obeys the module gate as any explicit pick; so does a card
moved into such a module: it is taught when that module opens. A refused
`prereq` / `requires` switch falls back to the next pick skipping the live
card (none left: the session stops, as for a removal); a refused `next`
keeps the session where it is and the refusal reaches the tutor in the next
engine note. Once the prerequisites are taught, the normal pick returns to
the left card (it orders after them and requires them).

## 3. Undo (the Editor, build lane, `edit_refused` when impossible)
- `prereq`: Remove (`card_remove`) on any card of the edit suspends every
  live card of it (same `prereq_for` and `added`) in one step, each dropped
  from every `requires` with its `requires_of` kept (`card_ops.remove`), so
  Restore brings them back one by one. Refused below 3 live cards in the
  module, as any removal.
- `requires` / `move`: Restore (`card_restore`) on the live card that
  carries the mark reverts it in one step: `requires` back to the old list,
  the card back to its old module and order (the cards a move pushed down
  move back up), the mark dropped; refused if it would make a cycle (an
  edit since).
- `next` changes no data: nothing to undo.
