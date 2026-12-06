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
