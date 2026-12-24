# Tutor contract: the retained gate (kuhy, 2026-12-06)

Companion to `DOCS-contract-curriculum.md` §5/§6. kuhy finished his first
subject and wants it kept: "cards of this subject should get a PRIORITY: when
they need to be done they show FIRST, and tutor should stop me from solving
ANY subject before I solve the already learned subjects' cards".

## Definitions
- **Retained subject**: `meta.status == "completed"` (every module mastered,
  §6), not archived. `review_only` and every other status are not retained.
  Worker: `tutor/curriculum/retained.py` (`subjects`, `hold`); app:
  `SubjectMeta.retained`, `retainedSubjects`.
- **Retained due card**: a card of a retained subject in the review queue at
  now (§5: taught, `due <= now`, not flagged at the card's `rev`, not
  suspended).
- **Held**: at least one retained due card exists.

## 1. Queue order (both sides, golden vectors)
The due queue lists retained subjects' cards first, then the rest; each part
oldest `due` first, then by `subject/card` key. Worker `retained.queue`, app
`reviewQueue(..., retained:)`; both run `contract/retained_queue_vectors.json`
(`{"name","subjects":{s:{"status","cards":{c:{"rev","suspended"}}}},
"events":[...],"checks":[{"now","queue":[key...],"retained":[key...]}]}`,
order exact). The PC drill (`drill_next`) asks a retained due card before any
other card.

## 2. The hard gate (worker)
While held, no subject opens a new (untaught) card, started module or not:

| Entry point | While held |
|---|---|
| `session_start` (Home's Continue/Learn, `/api/start`, the phone), `next`, C4 `module` start (a live session on it is reused as is), `EditFlow` leaving a removed card | `SubjectSource.pick` -> `no_card_left` |
| explicit untaught `card` (`session_start` with `card`) | `locked` |
| `session_resume`, Continue / C4 reuse of an open session on an untaught card (`CardFlow.resume_session`, `phase_gate.hold_resume`) | `locked` (the pick's, for that card) |
| `read_next` (model-free read mode) | `{"empty": true, "retained_due": n}`, nothing opened |

Never held: every review (app, phone, gate review, drill), an explicit
already taught card (re-teach, struggle help `struggle: true`, Claude's
check of a card read without it, `check_marks`), the live session's
`message` replies and its own `card_done` (a card already open finishes),
the tutor's session switch to a card it names (`prereq` / `requires` /
`next`, `DOCS-contract-deck-edits.md` §2: `pick(..., opened=)`),
`resume_latest` at worker start, `follow_up_open`, `card_done` (manual mark),
practice tasks, mock interviews, the coach and SQL lessons. C3
(`DOCS-contract-theory-phase.md`) is checked first: a refused module answers
as before. A subject with nothing left to teach answers its plain
`no_card_left` (the retained cards are not added: reviewing them opens
nothing there).

## 3. The refusal
`no_card_left` / `locked` gain, when the retained gate holds the card:
- `gate_cards`: the retained due cards first, as `"subject/card"` keys (queue
  order), then the subject's own module-gate cards (bare ids, §6) when that
  gate holds too; `gate_unchecked` names only the latter.
- `retained_due`: how many of `gate_cards` are retained (absent when 0).
- `next: "reviews_due"`, `due_at`: the earliest retained due (ms). So the
  result kind is `blocked_no_card_due` / `blocked_locked_due`
  (`DOCS-relay-kinds.md`; no new kind).
- `error`: `<title> — review the N due cards first.`
  (`locked`: `<title> — “<module>” waits: ...`); the app writes its own line.

## 4. The app
- The gate review (`throughGate`, `gateItems`) takes a `subject/card` key as
  another subject's card: the refusal opens the retained cards' review inline
  (titled after their subject); passing them resends the request.
- The app may hold an old copy of a gate card.
- So `gateItems` gets a new copy of a card it would skip.
- The app shows the name of the subject if it finds no card.
- Home: while held, the main (filled) button is "Review retained cards (N)"
  (`HomeSnapshot.retainedDue`), opening Review on those cards only
  (`dueItems(retainedOnly: true)`); the session button stays, not filled.
- Outage chooser (`decideFallback`): retained due cards, in any scope, open
  their Review first. Read mode's held reply shows one glyph that opens it.

## The gate counts each subject (2026-12-13)
The user wants all due cards done before he learns new ones.
So the gate now counts each subject.

- `retained.hold` lists the due cards of all subjects.
- The cards of a done subject still lead the list.
- So a due card in any subject stops a new card, as in §2.
- It stops a new card in a module you are in, too.
- `retained_due` counts the `subject/card` keys in `gate_cards`.
- When a card is in both lists, `gate_cards` has it just once.
- The app line reads `Review the N due cards first.`
- Home fills the `Review (N due)` button while a card is due.
- Home puts the `RETAINED` button (§4) first when it shows it.

## The lock's subjects count only their own cards (2026-12-13)
The user wants the `LC` work to stay just `LC` work.
- `retained.hold` counts just the own due cards of a `GATED` subject.
- `GATED` lists the two `LC` subjects of `theory_phase.py`.
- Due cards of other subjects never stop it.
- So the lock never sends you to them.
- Their own due cards never stop a new card of any other subject.
