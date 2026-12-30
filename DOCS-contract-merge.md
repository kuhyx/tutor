# Tutor contract: merging subjects (PC only)

Companion to `DOCS-contract-curriculum.md` §1a. Code:
`tutor/curriculum/merge.py` (builds the merged subject) and
`tutor/curriculum/merge_cli.py` (checks, writes, moves).

`python -m tutor merge-subjects --into ID --title T [--goal G] [--dry-run]
[--data DIR] SRC SRC...` makes one new subject of whole subjects that have
no history. `--dry-run` prints the merged subject and every change; nothing
is written.
- Refused (exit 2, nothing written): any file of the data dir names a
  source or `ID` as a value, key part or path part (`log.jsonl` events are
  immutable and keyed on `s`; transcripts, rework sessions,
  `module_state.json`, `review_due.json`, post-mortems, redraft runs...;
  `subjects/` and `backups/` are not read); `ID` exists or was merged away;
  a source is not `active` with an approved plan, has a `generating` module
  or an unknown file; module or card ids clash. Not on `--dry-run`: a reply
  is in flight (the deploy script's rule); on the live data dir, the live
  release has no `merge.py` (deploy first: an older release caps a plan at
  16 KB and its fold would fail on the merged plan); a source file changed
  while merging.
- The merged subject: modules concatenated in source `meta.created` order,
  ids, `requires`, statuses, flags and cards unchanged; plan `rev` 1,
  approved, `notes` name the sources; meta `active`, `rev` 1, `created` =
  the oldest source's, `goal` = `T: <source titles>` (no URL). Every module
  without `requires` stays `ready`: §6 unlocks such a module on approve, so a
  `locked` one would be unlocked again and drafted twice; the module gate
  (§6) teaches the open modules in plan order. Cards, `paths.json` and
  concepts are kept (ids stable). Profiles: equal slots kept; `domain`,
  `background`, `concepts` joined; other differing slots take a new
  profile's generic wording. A merged plan may pass 12 modules (that bound
  is a draft's, `plan_checks`) and 16 KB: a plan is capped at 48 KB
  (`subject_store.MAX_PLAN_BYTES`, `DOCS-contract.md` §9).
- Pinned pages: each module keeps its source's (goal URLs, or its own entry)
  in `subjects/{id}/pinned.json` (`{"module id": [url...]}`, PC only); card
  drafting uses a module's entry before the goal's URLs (`webpages.module_pins`).
- Removal: the source dirs move unchanged to `backups/merge-<time>-<ID>/`
  with `UNDO.txt`; one `subject_archive` event per source (the archive path:
  the worker deletes `subjects/{src}` from RTDB, bumps `rev.catalog`, the
  id stays taken, also after a restart); `subject_merges.json` (data dir)
  maps each source to `ID`, and the worker PUTs `prefs/current_subject` = `ID`
  when it names a merged-away source (its only write to `prefs`).

## `ID` can name one of the old subjects

Then `ID` keeps its name, its files, and its log.
It takes in each of the other subjects.
Those subjects can have a log too.
`absorb.py` holds this part.
`merge_checks.py` holds the checks, and `merge_undo.py` writes `UNDO.txt`.
Now the live release needs `absorb.py`, not `merge.py`.

The tool sets these parts of `ID`:

- The tool adds one to `rev` in `meta.json` and in `plan.json`.
- `ID` keeps `created` and the old plans.
- You give it a new `--title` and `--goal`.
- The plan puts a subject first when one more subject `needs` it.
- The tool makes each `needs` name a module of `ID`.
- `ID` keeps one card when both have the same card.

The tool adds these events to the log:

- It writes each old event once more, and `s` names `ID`.
- The new event keeps its `at` and gets a new `eid`.
- Each old device gets one new `dev` for `ID`.
- The tool puts `6d657267-` at the start of that `dev`.
- The new event has no `dur_ms`, since `ledger.json` holds that time.
- The tool folds the log and checks each card.
- The worker sends these events to `log/{dev}`.

The tool writes no file when it finds one of these:

- Both subjects use one card `id` for two cards.
- One more subject has the old subject in its `needs`.
- The old subject has a live session from the last day.
- A file names the old subject, and `_PAST` does not list that file.
- The new events give a card a new state.

The tool puts the old files of `ID` in `backups/` too.

## The `reshape-subject` tool cuts a subject into new modules

`python -m tutor reshape-subject ID --plan FILE [--cards-from COPY] [--dry-run]`

`tutor/curriculum/reshape.py` shows what `FILE` holds.

- Each card keeps its ID, its past, and its due date.
- `FILE` must give each live card a module.
- The worker writes more cards for a module that has old cards.
- `--cards-from` adds the new cards of a copy.
- The tool checks the quote of each new card.
- Exit 2 means the tool wrote no file.
- The tool writes no file while the worker writes cards.
- The new `meta.rev` sends the subject to the phone.
- `backups/reshape-<time>-<id>/UNDO.txt` shows how to go back.
