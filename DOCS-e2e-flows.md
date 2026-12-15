# Agent E2E: the sandbox flows F1-F21

The sandbox is described in README "Agent E2E"; F22 and later are in
`DOCS-e2e-learn.md`. Run each command as its own call from the repo root;
each ends in under 60 s. Exit 0 = PASS.

```bash
scripts/e2e_sandbox.sh build                                    # after app changes (~25 s)
scripts/e2e_sandbox.sh up --as-of "2026-10-17 22:00"            # F1 sandbox
scripts/e2e_sandbox.sh flow F1 send   # Continue learning; then `flow F1 wait`, `flow F1 check`:
                                        # E2E_CARD (vhost-what) + tutor message
scripts/e2e_sandbox.sh up --as-of "2026-10-20 17:24:30"         # E2E_SESSION at card end
scripts/e2e_sandbox.sh flow F3 send   # card end: a follow-up (then wait, check): answered,
                                        # with a trace and Thinking panel; credit goes on
scripts/e2e_sandbox.sh flow F4 send   # Stop here, History -> "Ask a follow-up" (then wait,
                                        # check): answered
scripts/e2e_sandbox.sh up --struggle --as-of "2026-10-20 17:24:30"  # F5: 2 Again seeded
scripts/e2e_sandbox.sh flow F5 send   # Review (N due) -> Again -> "Get help" (then wait,
                                        # check): struggle start + rule 16; untaught refused
scripts/e2e_sandbox.sh up --as-of "2026-10-24 20:00" --carry 130  # F6: fake clock, 130 min
scripts/e2e_sandbox.sh flow F6         # carry-<day>-m<n> row, stats, "Banked B min · prepaid P"
scripts/e2e_sandbox.sh restart         # a second worker start on the same sandbox
scripts/e2e_sandbox.sh flow F6 again   # the ledger is unchanged: no duplicate carry row
scripts/e2e_sandbox.sh up                                       # F7: the desktop Focus screen
scripts/e2e_sandbox.sh flow F7   # project, no subjects -> Start -> notification click (no
                                   # check-in) -> "Still working" tap -> Stop; activity.jsonl
                                   # in <sandbox>/focus (never the live dir)
scripts/e2e_sandbox.sh up --nocard due                        # F12: no card left (or `review`
scripts/e2e_sandbox.sh flow F12  # with E2E_SUBJECT=how-a-car-works): result `kind` +
                                   # `error` + `next`; the app speaks its own line (DOCS-relay-kinds.md)
scripts/e2e_sandbox.sh flow F9   # fresh `up` each: check-in card at 421 s, rated -> tutor/heartbeat
scripts/e2e_sandbox.sh flow F10  # card rated at 650 s (lapsed) -> start, start; still graded
scripts/e2e_sandbox.sh flow F19  # fresh `up`: archive a subject on Home, then undo it
scripts/e2e_sandbox.sh up --gate   # F21 (no --as-of: a model turn): 2 unpassed cards hold N;
                                     # today's data: E2E_SUBJECT=product-and-design-taste
scripts/e2e_sandbox.sh flow F21 send  # Continue -> review opens, "2 left" -> Good x2 -> Next
                                        # goes out by itself (then wait, check): N's card live
scripts/e2e_sandbox.sh down
```

## These flags set up the sandbox

`--as-of` (`HH:MM` or `HH:MM:SS`) sets the copy back to a time that you name.
It drops later log events, transcripts, drill logs, and old transcripts' late parts.
The sandbox worker runs `libfaketime` from that time, past or yet to come.
The app and the emulator keep the real clock.
`--gate` (`scripts/e2e_gate.py`) finds `N`, the first module that you did not start.
It marks each card before `N` as taught, and it rates them Good.
It leaves the last two cards of the module before `N` with no pass.
It checks that the worker would pick the same card.
`--struggle` (`scripts/e2e_seed.py`) gives the first due card of the subject two Again rates.
A fresh device gives those rates, so the Again of `F5` makes the third.
Then `Review` gives you help.
The `<sandbox>/f5_seed.json` file holds the names of that card and a known new one.
`--carry N` puts `N` minutes in the sandbox ledger, signed with its throw out key.
They fill the end of the day before the worker's date.
The server logs each system prompt to `<sandbox>/prompts.jsonl`.
`F5` finds rule 16 there.
The first turn of `F5` makes one real model turn, as `F1` does.
`F6` calls no model.
A flow exits 0 on a pass.
If it fails, it prints `FAIL <flow> step N: ...`, the page's log errors, and a `_fail.png`.
