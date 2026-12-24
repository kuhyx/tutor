# Evening gate (`tutor/gate.py`)

`python3 -m tutor.gate --production --evening` is the tutor rung of the evening
chain (`gatelock.evening_chain`). Paid today (`earned_time.credit_units(TUTOR)`
reaches `max_units`, quota 15 / 30 / 50 minutes by weekday): exit 0, no window.
No X within 10 s: exit 3. Otherwise a HARD gatelock window (arbiter rank 150)
shows minutes against the quota as a segmented bar, with two controls that work
from t=0: open the tutor (study mode: the grab comes down, the page
`http://127.0.0.1:8778/app/` opens, a strip stays on top, "back" re-grabs; no
timeout, like leetcode-guard) and end the evening (exit 10). The credit landing
closes it (exit 0) within ~3 s. Read-only: it never writes the ledger. No words
on screen (textgate).

## The tutor holds the screen (2026-12-24)

You press the button for the tutor, and the tutor takes the full screen.
You can not close it, and the keys of the desktop do nothing.

- The strip stays on top. Its back button brings the lock back.
- You do your minutes, and the PC is free.
- The program `exercise_hold` from `leetcode-guard` holds the screen (`tutor/gate_hold.py`).
- The desktop needs the mode `exercise` for this. If it has none, you get the page in the browser.
- You get the browser too if that program dies. The keys work again then.
- The program ends if the gate dies.

The test `scripts/e2e_gate_hold.py` shows all this on a hidden screen.

## The Python it needs

It runs under `/usr/bin/python3`, so `tutor` must import there without the
venv. The gate modules (`gate*.py`) need only stdlib, `gatelock` and
`earned_time`; `tutor/__init__.py` is empty. Install (system python, no deps,
editable from this checkout, as book-guard):

    /usr/bin/python3 -m pip install --user --break-system-packages --no-deps -q -e ~/src/tutor

Verify: `cd / && /usr/bin/python3 -c 'import tutor.gate'`. The tutor server
keeps running from its own venv; this install does not touch it.

E2E (private Xvfb 3840x2160, scratch HOME, tmp signed ledger and key, fake
`xdg-open`, mtime canary on the live ledger): `scripts/e2e_evening_gate.sh up`,
then one of `paid | nox | credit | end | study | study-credit` per call,
`canary`, `down`. Screenshots land in `~/data/claude-scratch/e2e/tutor/shots/`.
