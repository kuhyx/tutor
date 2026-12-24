# Tutor contract: model tiers, card rules, interrogation paths, redraft

PC-only: nothing here is published to the phone. Part of
`DOCS-contract-cardgen.md` (the generation pipeline of `DOCS-contract-curriculum.md` §3).

- The ten card rules (`curriculum/quality.py`): one question per card; no
  unguessable name or number; an abbreviation card asks only for the
  expansion and carries a `mnemonic`; one term per card; a maths card answers
  with the formula; nothing subjective or hedged; a card the learner found
  hard carries a `mnemonic`; a list card ("which three ...") comes after one
  card per item and `requires` them (code only, where `requires` is known:
  drafting, not `card_edit`); never the source's exact words ("in two
  words", "what question does X say to ask"); a plain front (no source
  sentence turned into a question, no hiding negation, an outside term
  explained). The last three: `DOCS-cardgen-lessons-product-and-design-taste.md`.
  Code checks, then a judge call; a failing card is repaired by the model at
  most 3 times, then dropped (`curriculum/vet.py`).
- `curriculum/outline.py` and `curriculum/fanout.py` give the draft its speed.
  - The first call lists each card: its `id` and its `front`.
  - Opus makes that list at `high`; it writes each card at `high` too.
  - Then each card gets its own call. The pool runs 12 calls at once.
  - Then each card gets its own Lean check, judge call and fix.
  - Each card gets those checks right after its own draft call.
  - A card that needs a fix holds up no other card.
  - A fix for a bad card gets its own call too.
  - Each card's path gets its own call too.
  - The tutor writes the paths while the last judge reads the set.
  - The tutor runs the gate and the match at the same time.
  - The tutor runs the match again for a card the gate drops.
  - The tutor sends a card that fails the last judge straight to a fix.
  - That fix call sees why the card failed.
  - Twelve Lean proofs in one call took 15 to 30 minutes.
  - Now the worst card sets the time of the whole set.
- `tutor/tiers.py` picks a model for each job, on the PC only.
  - The draft tier runs `claude-opus-5-6` at `high`.
  - It writes the cards of each new module.
  - It writes the cards that `python -m tutor regenerate` asks for.
  - It checks the card rules and writes the paths.
  - It runs the `redraft` step too.
  - The `REPEAT` tier runs `claude-sonnet-5-5` at `high`.
  - It leads the live chat and writes the plans.
  - It serves `card_edit` and card splits.
  - One tier never does the work of the other tier.
  - When the draft tier fails, the module gets the state `failed`.
  - The module then shows the code `model_failed` or `claude_unavailable`.
  - `plan_approve` tries it again.
- Interrogation paths (PC-only, never published): `subjects/<id>/paths.json`,
  card id -> `{rev, path}`; `path` = `opening`, `probes`, `misconception`,
  `correction`, `hints`, `tell` (what to state, never ask: names, numbers,
  who a named person is, the source's own definitions, claims and coined
  terms), `pass_criterion` (the excerpt's point; a list card: every item in
  one uncued answer), `typed_follow_up`. Written
  by the draft tier per card revision; a path of another `rev` is stale and
  ignored, and the worker rewrites it in the background
  (`relay/redraft_task.py`). The tutor reads it as suggestions before its
  first question and may leave it whenever the learner does.
- Redraft (`python -m tutor redraft start|status|drain|report`, PC-only):
  every module with cards is drafted again by the draft tier from the pages
  its cards cite plus a fresh source search. The drafter, the relevance gate
  and the matcher all read the old cards with the learner's flags: a card
  that carries what an old card taught, or that a flag asks for, stays in
  the module, and a flagged card's id goes to the new card that does what
  the flag asks. A new card the model matches to
  an old one takes the old id with `rev`+1 (taught state and schedule carry
  over, flags clear); an old card with no match is `suspended:true`
  (`tutor.redraft` = ms); over 12 cards the model cuts the module: the first
  piece keeps the module id, the others get new ids right after it, each
  requires the one before, dependents require the last. A module with no
  passing card keeps its old cards. State in `$TUTOR_DATA/redraft/`; the
  live queue is drained by the server, which waits while a reply is in
  flight.
  CLI: `start` drafts archived subjects too and backs up `subjects/` to
  `~/.local/share/tutor/backups/subjects-<time>/` first; `status` lists the
  modules (exit 75 while any is pending); `report` writes
  `~/.local/state/tutor/redraft/<time>/report.md` (flagged cards before and
  after, rule violations per subject, suspended cards, modules that could not
  be redrafted). Rehearse on a copy: `start --data DIR`, then
  `drain --data DIR` (refuses the live data dir).
- A flag gets its card fixed at once (`curriculum/flag_fix.py`, 2026-12-13).
  - The server scans the log for flags each five `s` (`relay/flag_task.py`).
  - It reads each flag on the card's own `rev` (`curriculum/flag_scan.py`).
  - It skips a `suspended` card and a subject on the shelf (`subject_archive`).
  - It skips a module that a `redraft` run still holds.
  - Each module gets one task, and that task takes its cards in turn.
  - So a fix sees the cards of the last fix and adds none twice.
  - Each fix asks the draft tier once for the card's new text.
  - The model may add up to twelve small cards to learn first.
  - It may name cards that the module has, too.
  - Each card holds one fact; lots of small cards beat one big card.
  - A flag may want a whole field learnt first, such as Lean.
  - Then the fix puts a new module just in front of the card's module.
  - The card's module needs the new one, and its cards wait (`curriculum/plan_insert.py`).
  - No cap on the count of modules stops it.
  - A done subject turns `active` once more.
  - A flag may want a whole new subject first, such as Lean.
  - Then the fix adds that subject to the module's `needs` (`curriculum/flag_asks.py`).
  - The fix picks a subject that you have, or drafts a new one.
  - You still check a new subject's plan in the app, as for each subject.
  - The fix checks each proof in Lean when the subject wants Lean.
  - Lean's faults go back to the model; it gets four tries in all.
  - A new flag joins the fix that runs; the model keeps its last draft.
  - New cards go in first (`card_prereq`), then `card_edit` saves the card.
  - That save bumps the card's `rev` and so clears its flags.
  - Each fix notes its flags' `eid` in `redraft/auto.json`, so it tries each flag once.
  - A failed fix notes no `eid`; the task tries the card in ten `min`.
  - Each fix writes a row to `redraft/flag_fixes.json`; `module` names a new module.
