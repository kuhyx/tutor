# Carry-over bank contract

Extra tutor minutes done on one day (past that day's quota) are banked and
spent automatically on later days, like leetcode-guard's credit bank.
Code: `tutor/carry.py`. Tests: `tutor/tests/test_carry.py`,
`tutor/tests/test_carry_wiring.py`.

## Balance (derived, never stored)

The balance is recomputed from the verified ledger
(`~/.local/share/tutor/ledger.json`, rows `earned_time.verified` accepts) on
every call. Nothing else holds it, so there is no state to drift.

- `quota_d`: from `PACE_FROM` on, the year pace sets it (see the last part).
- Before `PACE_FROM`, `earned_time.tutor_quota_for(d)` sets it.
- `paid_d` = verified tutor minutes whose `detail.ended_at` falls on local day
  `d`, carry rows included (`ledger_pay.paying`; one `entry_id` pays once).
  Only `kind: "credit"` rows: a LeetCode minute (`leetcode_theory`,
  `DOCS-contract-theory-phase.md` "Row kinds") is the guard's and never banks.
- `spent_d` = minutes of the verified carry rows of day `d` in the ledger.
- `deposit_d` = `max(0, paid_d - quota_d)`.
- From `CARRY_FROM` = 2026-10-23, day by day in order:
  `balance = clamp(balance - spent_d + deposit_d, 0, BANK_CAP)`, with
  `BANK_CAP` = 100. Days before `CARRY_FROM` deposit nothing.

`spent_d` for a past day is what the ledger holds, not
`min(balance, quota_d)`. A day the worker never ran on (PC off) keeps the
balance; nothing is back-filled for it. Carry minutes count in `paid_d`, so
own minutes on a day the carry already filled are banked again in full. That
gives the same balance as spending own minutes first.

## Spend (today only)

`target` = `min(balance before today, quota_today)`. When the ledger pays
less carry today than `target`, one row tops it up:

```json
{"kind": "credit", "entry_id": "carry-2026-10-24-m20", "day": "2026-10-24",
 "created_at": 1792832400.0,
 "detail": {"session_id": "carry-2026-10-24", "block": 20, "minutes": 20,
            "ended_at": 1792832400.0, "carry": true},
 "hmac": "..."}
```

- `n` in `carry-<day>-m<n>` is the day's cumulative target and `minutes` the
  delta over the carry already paid. These are the same semantics as a
  session's `-m<n>` rows.
- A rerun finds `target <= prepaid` and writes nothing. Every ledger write
  fires screen-locker's `earner-bonus.path`, so an idle pass must not write.
- A larger target later the same day writes only the delta under a new id.
  This happens when yesterday's late phone reviews are paid after midnight
  (`review_credit`, `_DAYS_BACK` = 1).
- `ended_at` = `created_at` = the write time, inside today. `day` = today.
  The i3blocks counter sums rows by `.day`.
- The read, compute and append happen under the ledger lock and a
  process-wide lock, so concurrent passes spend once.
- The writer's daily trim still applies. A carry row on a day already at the
  trim is cut, and its id is never retried, so the bank keeps the rest.

earned_time counts the row unchanged: `tutor_match` needs a positive int
`minutes` and `ended_at` in the day window. Nothing reads `entry_id`'s shape,
`block`, `carry` or `session_id`. Its own clamp is unchanged:
`min(60, minutes * 60 // quota)` units a day.

## Writer trim

`ledger_pay.DAILY_CAP_MINUTES` = `EARNER_CAP_MINUTES` (60) + `BANK_CAP`
(100) = 160. The writer records up to 160 minutes a day, so extra minutes
exist in the ledger to be banked. `stats.days[*].minutes` can now exceed 60.
`stats.today.credited_minutes` stays clamped at 60.

## Who spends

Only the live worker (`tutor/relay`), with its own clock:

- at startup (`Relay.start`, beside the Anki watch, not waiting on RTDB);
- on every curriculum sync (about 60 s, and around every request), right
  after the app-review credit pass;
- before it publishes `stats` (`Publisher.stats`).

`curriculum.stats.stats()` only reads the bank. An HTTP-only server
(`TUTOR_RELAY=0`, the deploy smoke test) never spends. The smoke test and
the E2E sandbox run on a data-dir copy without `ledger.json` and with a
throwaway key.

## Stats

`stats.today` gains two keys:

- `banked`: the balance after today so far, today's spend and deposit
  included.
- `prepaid`: the carry minutes the ledger pays today.

The app shows a savings glyph with "N · M" next to the credited counter (the
Session header and Home), only when either is > 0; the words "Banked N min ·
prepaid M" are its spoken label (the text-free UI, textgate). An older worker
sends neither key.

Carry prepays the quota in the morning, so kuhy's own minutes go to the bank
and the quota counter stays put (2026-11-26: "I did anki cards on my phone
but got no bonus time"). The carry order stays; the node says what kuhy
earned himself today instead (`tutor/today_minutes.py`, part e79be0be-1):

- `own_minutes`: today's verified `credit` minutes, carry rows
  (`carry-<day>-m<n>`) left out; leftover back-pay counts (it is own work).
- `lc_minutes`: today's `leetcode_theory` minutes (leetcode-guard pays them,
  never the tutor bonus).

The app shows each as its own glyph stat beside the bank, only when > 0
(`app/lib/ui/home_counters.dart`: a person glyph for own minutes, a code
glyph for LeetCode minutes, one hover word each). A review minute raises
`own_minutes` and `banked` by the same amount.

## Leftover rows

`tutor/leftover.py` pays the part minutes that per-card clocks dropped
(kuhy, 2026-10-24). A new card's clock opens with the day's active seconds so
far modulo 60 (`carry_in` on its `start` event), and the live worker writes
`leftover-<day>-m<n>` rows for cards that were never seeded: `n` = the day's
`floor(closed active / 60) - closed units`, `minutes` the delta, and
`ended_at` = the write time. They are ordinary (non-carry) rows. A past day's
back-pay counts in today's `paid_d`, so what passes today's quota is banked.
Startup pays every day; the curriculum sync pays today and yesterday, before
the carry spend.

## The lock view shows the month and the next two weeks

The lock view shows the own minutes that the gate asks each day.
The view lists the minutes for this day and the next 14 days.
Above the list, a grid shows each day of this month.
The cell of a past day shows `done/asked`.
The cell of this day shows `done/asked` too.
The grid puts a green tick on each met day.
It puts a red cross on each short day.
A later day shows the own minutes that the gate will ask.
You pick the test day: tap this day or a later one.
`app/lib/ui/unlock_month.dart` holds the grid.
It copies the pace view of `book-guard`.
It writes no row to `ledger.json`.
`tutor/forecast.py` and `carry.met_exactly` hold the code.
`app/lib/progress/unlock_forecast.dart` holds the port in the app.
`contract/forecast_vectors.json` holds the tests that both must pass.

- Each day meets its quota, no more and no less.
- The bank pays `max(target, prepaid)` on this day.
- The worker may not have paid it yet, but it still will.
- `left` holds the own minutes that this day still asks.
- `bank` holds what the bank keeps at the end of this day.
- On a day past this one, the bank pays `min(bank, quota)`.
- Your own work must fill the rest of the quota.
- One test day can add or drop `N` minutes.
- The bank keeps each minute past the ask, up to `BANK_CAP`.
- A day with too few minutes keeps the gate shut, and banks none.

`stats.forecast` holds the facts that the walk needs.
So the app runs the test day with no trip to the PC.
The node has these keys: `day`, `quota`, `carry`, `left`, `bank`, `cap`, `quotas`, `past`.
`quotas` lists the quota of each day from the next day on.
`carry.quota_for` sets them.
The list holds 14 days, or the rest of the month if that is more.
`past` lists the quota of each day of this month before this day.
`stats.days` gives the `done` minutes of those days.
An old worker sends no `past`, and then those days show `-`.
This repo keeps no copy of the rule.
An old worker sends no node, and then the view shows no days.
`python -m tutor forecast [--days N] [--sim ±N[@YYYY-MM-DD]]` prints the same walk.

## The year pace sets the quota

Each year asks `250 h`: `15,000` minutes, or `~41` a day.
We do not pick `5000 h`.
That takes `13.7 h` each day, more than a full-time job (`~1,800 h`).
The old quotas give `~178 h` a year.
So the new goal adds just a small step.
`YEAR_TARGET_HOURS` sets the goal, and you can change it.
The first year asks only the share of its days from `PACE_FROM` on.
For `2026`, that gives `681` minutes.
At dawn, each day asks `ceil(owed * weight / rest)` minutes.
`owed` holds the goal less the minutes that past days put in.
`weight` gives `15` to `Tue-Thu`, `30` to `Mon/Fri`, `50` to `Sat/Sun`.
`rest` sums the `weight` of each day from now to the year's end.
A day asks `160` at most (`ASK_CAP_MINUTES`).
A day puts in at most its ask.
The bank takes the rest, and it pays the next days first.
When a day falls short, `owed` keeps the gap.
So the next dawns split it on the rest of the year by `weight`.
A new year sets `owed` to `15,000` plus the gap of the last year.
A rule adds 90 minutes to each week.
`EXTRA_FROM` sets the first day, `2027-01-03`.
`EXTRA_TO` ends the rule on `2027-03-31`.
The year still asks `250 h`.
These minutes cut no ask before `2027-04-01`.
From that day, each minute you did cuts the asks.
The rule drops the minutes you did not do.
`earned_time` (`0.32.0`) holds the rule.
The gate and the prize use it too.
The gate wants the ask of the day.
A met ask earns the full prize.
An ask of `0` earns the full prize at once.
The plan for the next days holds that each day meets its ask.
A short test day leaves the later asks as they are.
The app reads those quotas from `stats.forecast.quotas`.
