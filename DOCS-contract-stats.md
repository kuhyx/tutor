# The tutor app reads the stats node and shows these screens

This file holds parts 7 and 8 of `DOCS-contract-curriculum.md`.
We moved them here, so that file has room to grow.
This file takes the new screens and the new `stats` keys.

## Part 7: the worker builds the stats node

```json
{"today":{"day":"2026-10-12","credited_minutes":23,"active_minutes":31,"target":60,"new":4},
 "days":{"2026-10-12":{"minutes":23,"taught":4,"reviews":31}}}
```

- `minutes` takes its count from the checked ledger (`progress.ledger_minutes_by_day`).
- The `Progress` view and the count at the top read it.
- `target` holds the quota of the day, from `tutor_quota_for`.
- The week sets the quota: 15 from `Tue` to `Thu`.
- The quota of `Mon` and `Fri` holds 30, and the two last days hold 50.
- Each quota held 60 up to `2026-10-12`.
- You earn the full prize when you meet it.
- `active_minutes` holds the time you spent on the chats that start this day.
- The `Session` bar shows the time of the whole day.
- Each new card starts a new chat, so a day has more chats.
- The bar shows the time of the one chat in a small font.
- `DOCS-contract-carry.md` sets the bank keys: `banked`, `prepaid` and `forecast`.
- `unavailable` holds the break that is on now, `{"until": <unix s>, "reason"}`, or `null`.
- `Start` reads it to pick the path with no model, and then it sends.
- An `until` in the past means that no break is on.
- The stats tick sends the node each 5 minutes.

## Part 8: the app shows these screens

These screens match the old `static/*.js` page, which we threw out.

- `Home` lists the subjects with `status` and how far each got.
  It has a box for a new subject in free text.
  It shows the count of cards due and if the PC is up.
  It shows the minutes the day earned, out of 60.
- `Plan` shows the draft, and you can change it.
  You can name, move, add or drop a module with no cards.
  You can set the modules that a module needs.
  A note sends `plan_revise`, and `Approve` signs the plan off.
  The screen tracks each change to `rev.catalog`.
  A `Plan changed` strip keeps the draft edits that you did not save.
- `Session` shows the chat from the log.
  Each ask has its own box.
  The app joins the text of each box in one `message`, as `questions.js` did.
  It shows the check strip, the art with its source, and the charts.
  It shows the phase while the PC works.
  The `Card done` tap shows the `Next card` and `Stop here` taps.
  You can mark a card done or switch the card.
  It lists the cards you know.
  A pill shows a stall or a pause.
- `History` lists `session_index`, with a switch for the old chats.
  It hides the chats that the app put off on its own.
  It shows a past transcript, with `Repeat` and `Continue` (`session_resume`).
  You can mark a card done or not done there.
- `Progress` shows the `stats.days` time line and the score of each module.
- `Editor` shows a subject, then a module, then the cards.
  It sends `card_edit`, and it can flag a card.
- `Review` runs part 5, and it works with no net.
- `Stats` shows the stats that `Anki` shows.
  You reach it from the `Home` list, or at `/stats`.
  The phone works them out from the log and the list it keeps.
  It plays the fold back (`app/lib/progress/anki_stats.dart`).
  It writes no data.
- `Unlock` shows the own minutes that the gate asks on each next day.
  You reach it from the `Home` list, or at `/unlock`.
  `DOCS-contract-carry.md` has the rules.
- `Report a problem` sends a note to `feedback/`.
  It shows one text box, and you can add files to the note.
  You can paste a file, pick files, or use the phone to snap one.
  The flag's place sets the session and the message, and you never see them.
