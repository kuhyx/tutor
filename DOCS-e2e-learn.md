# Agent E2E: the `/learn` flows F22-F28, the rework chat F29, F30, F31, F33 and F34

These flows drive the LeetCode lock's learn button from the route to the
signed rows. The sandbox is described in README "Agent E2E"; the contracts
are in `DOCS-contract-theory-phase.md` (C3, C4), `DOCS-contract.md` §7 (C1)
and `DOCS-contract-module-state.md` (C2).

Run each command as its own call from the repo root; each ends in under 60 s.
Every flow needs a fresh `up`. None takes `--as-of`: F22 and F24 run a model
turn, and a faked clock breaks the model. Exit 0 = PASS.

```bash
S=scripts/e2e_sandbox.sh
LC=leetcode-easy-algorithms-in-typescript
SQL=mysql-8-for-timed-sql-coding-tests-joins-and
$S build                       # once per app change (~35 s)

# F22: the route teaches a granted module, pays a C1 row, flips C2 to done
$S up --learn $LC/prefix-sums --phase "theory $LC/prefix-sums"
$S flow F22 send               # then, one call each: wait, again, idle,
                               # reply, wait, check
# F23: a module outside `teachable` is refused; the subject's plan shows
$S up --phase "theory $LC/prefix-sums"
$S flow F23
# F24: SOLVE locks every LC plan tile; the ungated SQL subject still teaches
$S up --phase solve --unarchive $SQL
$S flow F24 send               # then: wait, check
# F25: no C3 file, then a badly signed one: refused, one warning each
$S up
$S flow F25 missing
$S flow F25 bad
# F26: a second --app window hands its route to the open one and closes
$S up --phase "theory $LC/prefix-sums"
$S flow F26
# F28: the second unit goes through the module gate first (one `up` each)
$S up --unit-gate fresh --phase "theory $LC/prefix-sums"
$S flow F28 send               # then: wait, lesson, idle, reply, wait, paid
$S up --unit-gate taught --phase "theory $LC/stack-queue"
$S flow F28 review             # then: wait, check
$S up --unit-gate taught --phase solve
$S flow F28 solve
# F27: under i3 the open window comes to the focused workspace
$S up --phase "theory $LC/prefix-sums"
scripts/e2e_i3_handover.sh     # optional argument: where to save the shot
# F29: the lock's ? rework chat adds cards; C2 flips back to done: false
$S up --phase solve --rework $LC/scans/matrix-diagonal-sum
$S flow F29 open               # then, one call each: send, wait, check
# F30: a phone review lands in log.jsonl and review_due.json in < 5 s
$S up
$S flow F30 rate               # then, after 60 s: idle (75 = call again)
# F31: a refused card_done shows the rewrite or the lock, never the draft
$S up --scripted               # the model is a queue the flow writes
$S flow F31 rewrite            # then: fallback (same sandbox)
E2E_SUBJECT=$LC $S up --scripted --learn $LC/prefix-sums --phase "theory $LC/prefix-sums"
E2E_SUBJECT=$LC $S flow F31 module   # or, on a fresh up of the same kind: waived
# F33: the model-free fallback (C3-C7, C9, C12) and per-module review (C15, C16)
$S up --outage rate_limit --fallback due
$S flow F33 due                # then, one call each: sheet, plan, planphone
$S up --outage rate_limit --fallback read
$S flow F33 read               # then: paid; restart --free-down; freedown
$S flow F33 free               # OmniRoute up; then freewait (75 = again), freecheck
$S up --outage rate_limit --fallback drill   # then: flow F33 drill
$S up --outage rate_limit --fallback empty   # then: flow F33 empty
$S up --outage rate_limit --fallback read    # then: flow F33 phone
E2E_SUBJECT=product-and-design-taste $S up --fallback gate   # no outage
E2E_SUBJECT=product-and-design-taste $S flow F33 gate
E2E_SUBJECT=product-and-design-taste $S flow F33 check   # then checkwait, checkfirst, checkwait,
#   checkdone, checknext, checkwait, checkwrong, checkwait, checkreply, checkwait, checkagain
$S up; $S flow F33 pregen          # then pregencheck (75 = again) once the worker drafted
# F34: offline-first from a cold start (no model)
$S up; $S flow F34
# `F35`: the PC gives a due card new text, and the app shows it
export E2E_SUBJECT=rags-pratical-theoretical
$S up --stale-gate; $S flow F35
$S down
```

- `scripts/e2e_stale_gate.py` runs `F35` in one call.
  It asks no model.
  - `up --stale-gate` leaves one due card in the copy.
  - That card holds up the next card of `E2E_SUBJECT`.
  - `E2E_SUBJECT` needs a new card, and it can't be a `LeetCode` one.
  - The flow taps `Continue learning`, and the app shows the due card.
  - The flow goes back and gives the card new text on the PC.
  - Then it flags the old text, as a phone would.
  - The app still holds the old text.
  - The flow taps the `Review the 1 due card first.` sign.
  - The app must show the new text.
  - The app from `c497687` shows no card there.

- F34 (`scripts/e2e_offline.py`, one call). The page loads with `keep=1`
  (`app/tool/e2e/main.dart`: the real IndexedDB store, so a reload is a
  cold start that finds what the last load kept). Chrome blocks the
  emulator's origin (`Network.setBlockedURLs`) instead of stopping it, so
  the data stays for the last check. It checks that a cold start offline
  opens Home with the offline cue and the kept current subject (not "Sync
  is locked"), that Progress shows the kept days without being opened
  online first, and that an offline "Learn this next" reads back at once.
  Once back online, it checks that a fresh profile with a memory store sees
  the pick on the database.

- F33 (`scripts/e2e_fallback_seed.py`). `up --outage R` (`rate_limit`,
  `overloaded`, `network`) writes an open window to the copy's
  `unavailable.jsonl` the way `unavailable.record` does, from the worker's
  now (the `--as-of` clock if given) to 2 h later. The worker then publishes
  `stats.today.unavailable`, and read mode and the drill keep working.
  `up --fallback B` seeds the copy's log for one branch of Start's chooser
  in `E2E_SUBJECT`. Home's Start looks at every subject, so in every branch
  no card of any subject comes due within 3 h; drill reviews clear the due
  cards, so no module is mastered and nothing new is drafted.
  - `due`: at least 2 cards of S due now.
  - `read`: at least 3 readable cards in S's first teachable module. Home's
    Start reads subjects in name order, so it may open another subject's
    card; a Start on S's tile gets the cards in `f33_seed.json`.
  - `drill`: every card of S's open modules (status `ready`/`mastered`)
    taught.
  - `empty`: nothing of S taught, every card of S's open modules flagged,
    and `progress.json` `cards_done` emptied.

  - `gate` (no `--outage`; needs an unstarted module after a taught one,
    e.g. `product-and-design-taste`): F21's gate seed, then its two
    unpassed cards untaught again, so they are S's only readable cards.

  `drill` and `empty` archive every other subject, so Home shows S alone.
  The seed checks its branch with the server's own pickers and fails `up`
  if the branch does not hold. It writes `<sandbox>/f33_seed.json`.
  `restart --free-down` restarts the worker with
  `TUTOR_FREE_GATEWAY=http://127.0.0.1:9`; it lasts until the next `up`. The
  shared `omniroute` container is never touched.
- F33 flow (`scripts/e2e_fallback.py`, one phase per call, each < 60 s).
  `due`: Home's Start opens the Review on every seeded due card, with no
  `session_start` sent and no error glyph. `read`: front, Flip, back and
  excerpt, Got it on one card and Again on the next; the log gets `taught`
  + `unchecked` (`src: read`) for both and a review rated 1 for Again, the
  taught count rises by 2. `paid`: one more card past 60 active seconds of
  the read run writes a `read-` credit row to the sandbox ledger and lifts
  `stats.today.own_minutes`. `freedown` (after `restart --free-down`): the
  banner's Free chat ends `free_unavailable` with its glyph; Start still
  opens read mode. `drill`, `empty`: the drill, or read mode's empty glyph.
  `phone` (412x915 viewport): the front, Flip and the rate glyphs sit
  wholly on screen. `sheet`: the subject tile's review glyph opens the
  module sheet with the server's due counts; a row opens that many cards.
  `plan`: the Plan (opened from the tile) shows a due button on exactly the
  modules with due cards; passing the smallest drops its button.
  `planphone`: the same on the phone's Plan grid. `gate`: read mode on the
  two seeded cards, then the server's own pick holds the next module on
  exactly them, unchecked. Continue is never tapped there: it opens a
  Claude check of an unchecked card first (spec Q10, `SubjectSource.pick`).
  `E2E_SHOTS=DIR` saves the frames as `DIR/f33_<phase>.png`.

- F30 (`scripts/e2e_log_wake.py`, no browser) plays a phone: a fresh device
  writes review events to `log/{dev}` on the emulator, sealed as the app
  does. `rate` prints the write -> `log.jsonl` delay of three ratings and the
  write -> `review_due.json` mtime delay of a fourth, and fails over 5 s, so a
  change that brings back the 60 s poll goes red. `idle` checks that the
  worker's own `log/` node stayed still and its CPU low for 60 s (no sync
  loop from its own push).
- `up --scripted` swaps the Claude CLI for `scripts/e2e_script_session.py`:
  each model turn is the next entry of `<sandbox>/model_script.json`, and
  every prompt the engine sent goes to `model_script.prompts.jsonl`. The
  engine, relay and app are the real ones. F31 `rewrite` starts a card whose
  requires are taught, then a second device marks one of them not done;
  `module` holds the draft while it moves the guard to `solve`
  (`scripts/e2e_done_refusal.py`). `waived` replays session 58ac
  (2026-11-22): a card whose require sits untaught in a module C3 refuses
  starts, and its `card_done` is kept, with no refusal or rewrite logged.

- `wait` exits 75 while the tutor's turn is pending, and F22's `idle` exits 75
  until a minute has passed since the tutor's message (a C1 row needs one
  active minute). Call the same command again.
- F22's `check` passes on either path: the tutor may end the card itself on
  the flow's reply (the model's choice). Then the C2 row is already written
  and the flow skips "Mark card done"; `send` refuses a module that was done
  before the flow started, so that row is always the flow's own.
- `up --phase "MODE [S/M ...]"` writes the guard's C3 row into the sandbox,
  signed with the sandbox key. `theory S/M ...` grants those modules, `solve`
  grants none, `bad S/M` carries a wrong `hmac`, and `missing` (the default)
  writes no file. `$S phase MODE [S/M ...]` rewrites the row of a running
  sandbox.
- `up --guard-theory '<json>'` serves a canned `GET /api/theory` `theory` map
  (`DOCS-contract-leetcode-bar.md`) on a sandbox port for the LeetCode bar; a
  missing `day` is today's. Without it the sandbox server's route is a closed
  port (numbers `?`); it never reads the live guard.
- `up --learn S/M` teaches every card of module M but one, so the flow's one
  card finishes the module.
- `up --unarchive S` unarchives subject S in the copy. kuhy keeps SQL
  archived, and a route into an archived subject stays on Home.
- F22-F26 run Chromium on the Xvfb named by `E2E_DISPLAY` (default `:97`,
  3840x2160). F27 starts its own Xvfb and its own i3 from kuhy's config
  without the bar and the `exec` lines. It never touches his display or his
  i3 socket, and it saves the Xvfb root to
  `app/build/screens/e2e_i3_handover.png`: Read it.
- Flow ids moved up by one on 2026-11-22, when F21 became the module gate's
  flow: old F21 -> F22, F22 -> F23, F23 -> F24, F24 -> F25, F25 -> F26,
  F26 -> F27. Six older commit subjects still carry the old ids.
- F21 (README "Agent E2E") needs `E2E_SUBJECT=product-and-design-taste` on
  every call on today's data: the default subject has no unstarted module
  after a taught one, so `up --gate` refuses to seed it.
- F29 (`e2e_rework.py`): `up --rework S/M/SLUG` writes a synthetic guard
  history of SLUG (two submissions with code) to `<sandbox>/guard`, which the
  sandbox server reads as `TUTOR_GUARD_DATA`, and teaches the rest of M, so
  a row verified with the sandbox key reads `done: true` (the copied rows
  are signed with the real key; with no verified row, the rework's new card
  writes no `done: false` row at all). `scans` is the guard's unit for
  matrix-diagonal-sum's tags (array, matrix). `open` asserts the
  `rework_open` result counts the seeded submissions and saves the baseline;
  `check` run right after `open` is the red run (no rework card). `check`
  wants a new card of M with `tutor.source == "rework:SLUG"` and a new
  verified C2 row of M reading `done: false`, then saves the reopened chat
  as `app/build/screens/e2e_f29_rework.png`.
- F32 (`scripts/e2e_postmortem.py`, DOCS-contract-postmortem.md): a finished
  unit's post-mortem across tutor and guard, with no sandbox worker (its
  `up --scripted` scripts tutor turns, not the draft tier, and would race
  the driver). `watch.tick` runs in-process on a scratch tutor dir; the
  guard's real harvester, `--status` and first lock run run from
  `$E2E_GUARD_ROOT` (default `~/src/leetcode-guard`; point it at a worktree
  to test unlanded guard code) under the same scratch `$HOME` and key. The
  draft tier is one canned reply (`e2e_pm_reply.py`), or for C5 the real
  `ask_draft` against a closed port; todo tasks go to a fake MCP. One phase
  per call, exit 0 = PASS, logs in `$E2E_PM_EVIDENCE`:
  `setup main`, `finish main`, `c2`, `c3`, `c6`, `c7`; `setup c4`,
  `finish c4`, `c4-finish`, `c4-rev-edit`, `c4-rev-delete`,
  `c4-rev-control`; `setup c5`, `finish c5`, `c5-fail`, `c5-retry`; `down`.
  `c3` was red until the revision's `at` was stamped before the apply
  (2026-11-23): the apply's own `done: false` must be later than `at`.
