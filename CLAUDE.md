# tutor -- notes for agents

Read README.md first. These are the invariants that are easy to break.

## Invariants

- **The live server runs from a frozen release**, never the working tree.
  Put a change live only with `scripts/tutor_deploy.sh`; it refuses to swap
  while a reply is in flight. The live server is `tutor.service`; never
  stop or restart it by hand mid-session, and never start a second server
  on :8778 (same relay device id: it would steal the live worker's claims).
- **Always put a finished change live yourself, on the PC and on his phone.**
  Do both once its tests pass, and never ask first.
  kuhy, 2026-12-30: "claude should always put newest version on phone too".
  - PC: run `scripts/deploy.sh`.
  - Phone: run `~/.claude/scripts/phone_deploy.sh ~/src/tutor/app --release`.
  - The PhD app shows the tutor too: raise its tag, then release it.
  - Tell him the result, and say why if a step fails.
- **The live server is Dart** (`packages/tutor_server`, since 2027-01-02).
  `scripts/tutor_program.sh` starts it, and runs Python for the commands that
  are not in Dart yet (`peer`, `teach`, `redraft`...). Python uses the same
  files; the way back is `scripts/pc_side.sh python` (`dart` returns, `status`
  shows). Until `tutor/` is deleted, a change of a rule goes into both, with a
  `*_twin.py` test. The Dart server does not drain a `redraft` queue: switch to
  Python for one.
- **The HTTP server only answers its own page.** `tutor/local_guard.py`
  refuses (403) any Host that is not a loopback origin of the bound port and
  requires `application/json` (415) plus a same-origin `Origin`, if sent, on
  every POST/PUT/PATCH/DELETE: a cross-site `text/plain` POST or a DNS-rebound
  name must never reach `/api/start` (it runs Claude). Pass `port=` to
  `create_app`; scripted clients must send `Content-Type: application/json`.
- **LeetCode minutes never pay the tutor bonus.** A minute on a
  `theory_phase.GATED` subject is a `kind: "leetcode_theory"` row
  (`ledger_pay.kind_for`), which leetcode-guard pays and earned_time and the
  carry bank skip. A reader of "already paid" must use `MINUTE_KINDS`; one of
  the tutor bonus `BONUS_KINDS` (`DOCS-contract-theory-phase.md` "Row kinds").
- **Tests never touch real data.** `tutor/tests/conftest.py` moves HOME, the
  data dir, the ledger key and the image cache into `tmp_path` and blocks
  the network. Keep it that way; the real ledger mints gaming time.
- **Every card is checked against its source by code.** `excerpt` is verbatim
  text from `source`. Never hand-edit an excerpt to "make it pass".
- **Ids are stable.** Session transcripts and the done-set key on card ids.
- **Other apps embed `app/` as a package** (`package:tutor/tutor.dart`,
  `TutorView`; the PhD app first). A host has no `firebase_local.dart`, no
  Kotlin channels and no `main()` of ours, so only `main.dart` may import
  `config/firebase_compiled.dart`, and a screen must work without the channels.
  A host depends on a tag: changed something it shows? Tag it (`vX.Y.Z`) and
  raise the ref in that app. Its agent makes the subject itself with
  `python -m tutor teach` (`DOCS-embed.md`); that sends
  requests to the live server and never drafts on its own.
- **Names are `tutor`** (renamed from `automation_tutor` 2026-10-12): env vars
  `TUTOR_*`, data `~/.local/share/tutor`, logs `~/.local/state/tutor`,
  releases `~/.local/lib/tutor-live`, caches `~/.cache/tutor/`. The old
  `~/.local/share/automation_tutor` and `~/.local/state/automation_tutor` are
  read-only backups; never write to them.

## Layout

- `packages/tutor_gate/` -- the window of the lock (`DOCS-evening-gate.md`); `tutor gate` of the server starts it.
- `packages/tutor_server/` -- the live server in Dart; `tutor_core` is shared with `app/`, `claude_agent` drives the `claude` CLI, `code_runner` runs code in a sandbox.
- `tutor/` -- the same server in Python, the way back (Starlette: `/` -> `/app/`, the scripted-run API, `/media/`), engine, session, credit.
- `tutor/cards.py`, `tutor/sources.py` -- the card format and the excerpt check.
- `subjects/automation/deck/<topic>.json` -- the PLC / OT security cards;
  `subjects/automation/profile.json` -- the PLC wording of the tutor's rules.
- `tutor/curriculum/` -- generic subjects: plans, just-in-time cards, the
  event-log fold + FSRS, unlock rules, `migrate`; contract in
  `DOCS-contract-curriculum.md`, golden vectors in `contract/`.
- `tutor/practice/` + `tutor/relay/practice*.py` -- per-module practice
  tasks (scenario, own repo, sandboxed lab); contract in
  `DOCS-contract-practice.md`.
- `tests/` -- cards/sources tests; `tutor/tests/` -- everything else. Tests
  read the frozen deck `tests/fixtures/deck` (`TUTOR_DECK_DIR`, set by the
  root `conftest.py`), never the repo deck: `redraft deck` rewrites that one.
- `scripts/tutor_deploy.sh`, `tutor_launch.sh`, `tutor_scripted_run.sh`.

## Commands

- install: `./install.sh` (installs + enables `tutor.service`, the live server; never restarts a running one; also writes the `~/.local/bin/tutor` launcher, `--launcher-only` just that)
- run: `./run.sh` (opens the desktop app at 127.0.0.1:8778/app/, starts `tutor.service` if down; `--no-open` skips the browser)
- deploy: `scripts/deploy.sh` (refuses an empty `app/lib/config/firebase_local.dart`, as a fresh worktree has: `fvm dart run tool/write_firebase_config.dart` in `app/` first; app web build, `scripts/build_server.sh` and `scripts/build_gate.sh`, then `scripts/tutor_deploy.sh`, which refuses a missing or stale build of any of them; smoke test, wait for idle, `systemctl --user restart tutor.service`)
- test: `.venv/bin/python -m pytest -q` (serial; the nightly run uses `-n 4`, locally `-n 6` runs it in parallel with pytest-xdist; tests that count host processes carry `@pytest.mark.exclusive_host` and run alone via the flock in `conftest.py`; a `-k` subset skips the whole-suite coverage gate, and a run from any other python, e.g. a board's `python3 -m pytest`, re-runs itself under `.venv`)
- nightly: `scripts/nightly.sh`
- server test: `cd packages/tutor_server && dart test test/<name>_test.dart` (75 = no build slot: again; the whole suite takes > 4 min; needs `.venv`, as the tests compare with Python)
- lock test: `cd packages/tutor_gate && flutter test`; the real window on hidden screens: `packages/tutor_gate/scripts/verify_nested.sh` (see `DOCS-evening-gate.md`)
- gate-steps: `scripts/gate_steps.sh` (the `test` gate as one command per line for the board's no-limit runner, each under 60 s: `scripts/setup_dev.sh`, as its fresh worktree has no `.venv`, then the suite in slices of 16 test files, then the `toolchain` test)
- commit-prep: `scripts/commit_prep.sh` (for the no-limit runner: before its autofix and bump commits it stages the change and runs each printed line as its own step under 60 s; the lines build `.venv` if missing and stamp the staged tree for the pytest hook)
- commit flow: `git add`, then `git commit`. The pytest hook runs the tests of the change for a few seconds (`scripts/fit.sh`); a failure in that time fails the commit, and the nightly run (`scripts/nightly.sh`) runs all tests at 100% branch coverage. To run all here first: `.venv/bin/python scripts/pytest_stamp.py run` until it prints `stamp written` or `no stamp needed` (each call < 60 s; `--full` for the whole suite); the hook then passes at once for that staged tree
- test-changed: `scripts/test_changed.sh`
- redraft (every module's cards drafted again by Opus; README "Redraft"): `.venv/bin/python -m tutor redraft start` (backs up `subjects/`, queues one unit per module; the live server drains the queue and waits while a reply is in flight), `status` (75 = pending, 1 = a unit failed), `report` (prints the report path); a dry run on a copy: `start --data DIR`, then `drain --data DIR` as a `systemd-run --user` unit (it refuses the live data dir)
- a subject for another app's agent: `~/src/tutor/.venv/bin/python -m tutor teach --app <app> --title <title> --goal "..." --note <file> --approve` (prints one JSON line; 75 = still drafting: again, 1 = failed)
- code_runner (bubblewrap example runner, was kuhyx/utils): in-repo at `packages/code_runner`, editable via `scripts/setup_dev.sh`; its tests run in the same suite and coverage gate; system python: `packages/code_runner/install.sh`
- lint: n/a: dropped (kuhy, 2026-11-27)
- coverage: `.venv/bin/python -m pytest -n 4 -q --cov --cov-branch --cov-report=lcov:coverage.lcov`
- coverage-gaps: `coverage-gaps coverage.lcov`
- app deps: `cd app && fvm flutter pub get && dart run tool/write_firebase_config.dart`
- app analyze: `cd app && fvm flutter analyze`
- app test + coverage (full suite): `app/tool/test_all.sh` (three jobs of ~20 s; `TEST_ALL_UI_PARTS=6` cuts the screens finer when the machine is so loaded that the 60 s cap kills one; each one `flutter test --coverage` through `capped.sh` and todoImplementer's build wrapper, which the script puts on `PATH` and which compiles all test files as a few bundles, then `tool/check_coverage.dart`; 75 = no build slot, call again; a green tree is remembered). Do not split it into chunks: each one compiles the app again (48 chunks took 10 min and more). The tests of a change: `scripts/app_test_files.sh test/<path>_test.dart...` (from the root; ~10 s a file on a busy PC: one file per run passes the queue of full builds, with its build folder in RAM); a commit needs no more, the nightly run does the full suite. A `test()` that hangs fails after 10 s (`app/dart_test.yaml`), so hung tests do not hold a build slot
- app build (desktop, served at /app/): `cd app && fvm flutter pub get`, then `scripts/build_web.sh app` (what `scripts/deploy.sh` runs: ~35 s, or 0 s when no input of the app changed since one of the last three builds, which it keeps in `~/.cache/tutor-deploy/web`)
- app build (Android APK, arm64, kuhy release key): `scripts/build_apk.sh prep [--phone SERIAL]`, then `kernel`, `dart`, `res`, `jvm`, `libs`, `r8`, `apk` (one call each, each < 40 s cold at load 17 under `CAP_MEM=4G CAP_CPU_PCT=50 ~/.claude/scripts/capped.sh`; each prints the next). Never a bare `flutter build apk --release`: one 2-4 min action that holds a build slot over 60 s (perf.heavybuild, `tutor:heavy-flutter-build`). Output: `app/build/app/outputs/flutter-apk/app-release.apk`
- local subject (no Firebase account: app, server and RTDB emulator on 127.0.0.1; README "You can learn one subject with no `Firebase`"): `scripts/local_tutor.sh KIT SOURCE [--no-open]`; `scripts/local_tutor.py` builds on `scripts/e2e_server.py`, `scripts/local_exam.py` is the exam; ports 8790/8789 (`TUTOR_LOCAL_PORT`, `TUTOR_LOCAL_DB_PORT`)
- agent E2E (real app + engine + relay on a data-dir copy and a local RTDB emulator over plain HTTP/1.1, as production; README "Agent E2E"): `scripts/e2e_sandbox.sh build`, then `up [--as-of "YYYY-MM-DD HH:MM"]`, `flow F1|F3|F4 send`, then `wait` (75 = pending: again), `check`; F5: `up --struggle --as-of "2026-10-20 17:24:30"`, `flow F5 send|wait|check`; F6: `up --as-of "2026-10-24 20:00" --carry 130`, `flow F6`, `restart`, `flow F6 again`; F7 (desktop Focus screen, sandboxed `FOCUS_PROJECT_DATA`): `up`, `flow F7`; F9/F10 (check-in card): a fresh `up` each, `flow F9`, `flow F10`;  F15 (interview milestone row): a fresh `up`, `flow F15` (`send` only creates the project, `check` only asserts); F11 (unbacked line, needs focus_project >= 0.10.0 in `E2E_FOCUS_SRC`): a fresh `up`, `flow F11`; F12 (result kind of a forced no_card_left): `up --nocard due|review`, `flow F12`; F13 (outage codes + glyphs, no model turn): a fresh `up`, `flow F13 rate_limit|overloaded|network` (one call each), then Read the three frames; F14 (real failures, one phase per call): `up`, `flow F14 drill`, `flow F14 coach`, then `restart --model-down network|refuse` and `flow F14 subject`, `flow F14 module`, `restart --model-down <other>`, `flow F14 module-retry`; F16 (every code, no-card, pause and phase glyph; the flow plays the worker): `up`, `hold`, then `flow F16 codes|codes2|nocard|phases|pauses` (one call each) and Read the frames; F17 (a keyless desktop page recovers the e2e passphrase from the server, then the lock is the fallback): a fresh `up`, `flow F17`;  F18 (a split moves the session to the next card; resumes the live session, needs `up` without `--as-of`, a faked clock breaks the model): `flow F18 send|wait|check`; F19 (archive a subject on Home, then undo): a fresh `up`, `flow F19`; F20 (a planted interrogation path shapes the tutor's first turn and is shown nowhere; needs `up` without `--as-of` and `E2E_SUBJECT=<a subject with an untaught card, e.g. product-and-design-taste>` on every call): a fresh `up`, `flow F20 send|wait|check`; F21 (Next opens the module gate's review, passing it starts the next module; then the bubble's flag, the in-box hint bulb and Send; needs `up` without `--as-of` and a subject with an unstarted module after a taught one, e.g. `E2E_SUBJECT=product-and-design-taste` on every call): a fresh `up --gate`, `flow F21 send|wait|check`, then `flow F21 again` (75 = the hint's reply is pending: again); F22-F29 (the lock's `/learn/<subject>/<module>` route, the C3 refusals, the window hand-over, the `/rework` chat; `up --phase`, `up --learn`, `up --unarchive`, `up --rework`, `scripts/e2e_i3_handover.sh`), F30 (a phone review reaches `log.jsonl` in < 5 s: `flow F30 rate`, then `idle`) and F31 (a refused `card_done`; `up --scripted`, `flow F31 rewrite|fallback|module`) and F34 (offline-first cold start: a fresh `up`, `flow F34`) and F33 (the model-free fallback and per-module review: `up --outage rate_limit --fallback due|read|drill|empty`, `flow F33 due|sheet|plan|planphone|read|paid|freedown|drill|empty|phone` after `restart --free-down` for `freedown`; `E2E_SUBJECT=product-and-design-taste up --fallback gate`, `flow F33 gate`): commands in `DOCS-e2e-learn.md`; units are per worktree; `down` (one call each, < 60 s)
- phone slot E2E (the Pixel, a `com.kuhy.slotN` build from `phone_deploy.sh --slot`, so `SYNC_NAMESPACE=sandbox/slotN`): `scripts/e2e_slot.sh up <n>` runs a worker on a data-dir copy against the real database under `/sandbox/slotN/` (`TUTOR_SYNC_NAMESPACE`), then `down`. On the slot, sign in with the SYNC account (the one whose uid is `kFirebaseSyncUid`, not the main one: the uid guard ends on the red glyph) and unlock with `~/.config/crdt-sync/password`; the passphrase dialog moves up when the keyboard opens, so tap its check where the screenshot shows it. A header under `sandbox/slotN/tutor/e2e` made with another passphrase locks the worker (`E2eWrongPassphraseError`): delete that sandbox subtree, never the live one
- app screenshots: `cd app && tool/build_fixture.sh`, serve with `TUTOR_WEBAPP_DIR=$PWD/build/web_fixture .venv/bin/python -m uvicorn --factory tutor.webapp:standalone_app --port 8791`, then `tool/screenshot.sh /session 1366x768 build/screens/x.png` (needs an Xvfb on :97)
