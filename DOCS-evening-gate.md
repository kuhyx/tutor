# You see the lock of the tutor (`tutor gate`)

The lock asks you for the tutor minutes of the day.
Dart runs the lock, and Flutter draws the window.

- At night, `evening_chain` starts the lock with `tutor gate --production --evening`.
- In the day, `tutor-gate.timer` starts the lock with `tutor gate --production --day`.
- It starts the lock one minute before `cs2-guard` starts its own.
- You did all the minutes of the day? Then you see no window (`exit 0`).
- The day asks you for 15, 30 or 50 minutes.
- `--evening` waits 10 seconds for the screen. Then it ends the run (`exit 3`).
- `--day` has no end to its wait for the screen.
- The bar shows the minutes you did.
- One button brings you to the tutor.
- `--evening` has one more button. It ends the night for you (`exit 10`).
- You do the last minute, and the lock lets you go in 3 seconds (`exit 0`).
- The lock reads your minutes. It does not write them.
- The screen has no words (`textgate`).

## You find each part here

- `scripts/tutor_program.sh gate` starts the lock. It picks Dart or Python.
- `packages/tutor_server/lib/src/gate/` checks the day and starts the window.
- `packages/tutor_gate/` has the code of the window.
- `scripts/build_gate.sh DIR` builds the window and puts it in `DIR/gate`.
- `tutor/gate*.py` has the old lock.

## The tutor holds the screen (2026-12-24)

You press the button for the tutor, and the tutor takes the full screen.
You can not close it, and the keys of the desktop do nothing.

- The strip stays on top. Its back button brings the lock back.
- You do your minutes, and the PC is free.
- The program `exercise_hold` from `leetcode-guard` holds the screen.
- The desktop needs the mode `exercise` for this. If it has none, you get the page in the browser.
- You get the browser too if that program dies. The keys work again then.
- The program ends if the gate dies.

## You get the old lock back

- `scripts/pc_side.sh python` brings the old server and the old lock back.
- `scripts/pc_side.sh dart` brings the new ones back.
- You have no Dart window? Then you get the lock in Python too.

The old lock needs the Python of the system (`/usr/bin/python3`).
This line shows if that Python finds the lock:

```sh
cd / && /usr/bin/python3 -c 'import tutor.gate'
```

This line puts the lock there:

```sh
/usr/bin/python3 -m pip install --user --break-system-packages --no-deps -q -e ~/src/tutor
```

## You test the lock

- `packages/tutor_server/test/gate_twin_test.dart` checks that Dart and Python say the same.
- `packages/tutor_gate/test/` checks that you can read and press all of it (`WCAG AAA`).
- `packages/tutor_gate/scripts/verify_nested.sh [WORD]` runs both locks. You do not see their screens.
- `BUILT=1` takes the last build. You find the shots in `/tmp/tutor_gate_nested`.
- `scripts/e2e_evening_gate.sh` and `scripts/e2e_gate_hold.py` test the old lock.
