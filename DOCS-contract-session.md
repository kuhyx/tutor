# Tutor contract: session projection, credit honesty, media

Split out of `DOCS-contract.md` §6, §7 and §8 (the contract wins on any conflict).

## 6. Session projection (worker-written except `user`)
```json
"meta": {"subject":"automation","card":{"id":"ld-x","front":"..."},"started":ms,
  "stopped":false,"card_done":false,"check_open":true,"n":14,"rev":31,
  "clock":{"active_seconds":412.5,"paused_reason":null,"awaiting_since":ms,"reply_timeout_s":600},
  "credited_minutes":6,"leetcode":{optional: DOCS-contract-leetcode-bar.md},
  "busy":{"rid":"...","phase":"thinking","since":ms,"text":"pending learner text"}}
"msgs/m0007": {"role":"tutor","text":"markdown","questions":["...","..."],"choices":[[],["a","b","c"]],"low_effort":false,
  "check":{"question":"...","concept":"...","choices":["a","b","c"]},"check_result":{"passed":true,"feedback":"..."},
  "images":[IMG],"diagrams":[DGM],"shader":SHD,"figure":FIG,"mastered_new":["..."],"notices":["Card removed: <front>"],"notice_kinds":["removed"],"card_done":false,"at":ms,"trace":[STEP]}
"msgs/m0008": {"role":"learner","text":"...","at":ms,"rid":"...","dev":"..."}
"msgs/m0009": {"role":"card","text":"<front>","card_id":"ld-y"}
"receipts/r0003": {"entry_id":"<sid>-m6","recorded":true,"minutes":1,"minutes_today":23,"error":null,"at":ms}
"user": {"archived":true}, "progress": {"rid":"...","steps":{"s0001":STEP,"s0002":STEP},"draft":{"e1":{"c0001":"text"}}}
```
- `busy` null when idle; `check`/`check_result` may be null. `user` is
  client-written; the live session can't be archived. `choices[i]` belongs to `questions[i]`, `check.choices` to the check: `[]` or 3 short answers (one right, unmarked). RTDB drops empty lists, so a client reads a missing `choices`, a missing index or null as `[]` (old transcripts have none). A box still holding a tapped choice, unedited, is sent as `A: <choice> (picked option)`; a tapped check answer never passes on its own (`tutor/picked.py`): the server takes back any pass, mastery and `card_done`, and a typed one-sentence why (check `choices` `[]`) is what passes.
- `STEP` = `{"kind":"thinking","text"}` | `{"kind":"tool","name":"WebSearch","input":"<query/url/command, <=150 ch>"}`: the model's summarized thinking and research, in order; adjacent thinking steps concatenate. `trace` = the final list (thinking <=8000 ch, <=30 tools; absent when empty), stored with the turn (`ui.trace` in `sessions/<sid>.jsonl`); display only, never in the resume primer or any prompt. `progress` (worker): PUT on a request's first flush, then PATCH `progress/steps` with only the new keys, at most every 0.5 s (desktop request) / 2 s (`device: phone`); DELETEd with `busy`; clients show it only while `meta.busy.rid == progress.rid`.
- Learner bubble appears only after the turn succeeds (as today); until then
  all devices show `busy.text` as a pending bubble. "Stalled" =
  `awaiting_since + 600 s < now` (client display only).
- `session_index/{sid}`: `{"started":"2026-10-12 17:04","subject":"automation","cards":[{"id","front","done","done_here"}],"active_minutes":12,"credited_minutes":12,"stopped":true,"auto_archived":false,"rev":31}`.
- `feedback/{fid}`: `{"text":"<=4000","files":[FILE],"session":sid|null,"msg":"m0007"|null,"dev","at":ms,"route":"/session"}`.
  The worker adds its copy of the message and writes `feedback.jsonl`.
  It then drops the node. The model never sees a note.

A note names its files as `FILE` = `{"upload":ulid,"chunks":n,"sha256","mime","name"}`.
The phone puts each file in `uploads/{ulid}` first, as `DOCS-contract-focus.md` says.
One file lets the text stay empty.
A new note has no `category`, and an old one keeps its own (2026-12-19).
The worker puts each file in `feedback_files/<fid>/` and lists it in `attachments`.

## 7. Credit honesty (worker only)
- Clock = existing `EngagementClock`, replayed only from local jsonl.
- Learner time `t_l = reply_time(received=req.created/1000, sent_at=req.sent_at/1000)`:
  `created` is RTDB server time, never the phone clock; `sent_at` can only move
  it up to `SEND_GRACE` = 300 s earlier; a value later than `created` ignored.
- Tutor time `t_t` = worker `time.time()` at final message commit.
- Worker measures skew (`.sv` write vs local) at startup + hourly; |skew| > 5 s
  warns and shows `skew_ms` in presence.
- Learner events logged with `t`,`rid`,`dev`. Ledger rows signed exactly as
  today (credit.py, earner `TUTOR`, `entry_id <sid>-m<n>`, cap 60/day,
  `confirmed_on` unset). RTDB `receipts`/`stats` are display only; earned_time
  never reads RTDB.
- C1 (leetcode-guard theory credit, 2026-11-22): a row written for a teaching
  turn of the live session (`Upkeep._pay`, `unit_credit.teaching_units`)
  also signs `detail.subject` (the subject slug) and `detail.module` (the
  module id of the card on screen when the span ended). A struggle session and
  a follow-up after `card_done` are teaching turns too. A lesson row never has
  `detail.activity`; app review and drill rows sign the same keys plus
  `activity: "review"` (`DOCS-contract-review-rows.md`). Anki, leftover, carry
  rows carry none; an other-session `backfill_today` row signs its own transcript `start`'s subject and card module (subject only if the card is gone).
  earned_time ignores the keys and pays the same minutes (`tutor/tests/test_credit_taught.py`). A minute on a GATED (LeetCode) subject is `kind: "leetcode_theory"`, never `credit`: `DOCS-contract-theory-phase.md` "Row kinds". C2, a module's signed done state: `DOCS-contract-module-state.md`. C3, the guard's teaching gate: `DOCS-contract-theory-phase.md`.
- An answer delayed by an offline phone earns only what `REPLY_TIMEOUT`
  (600 s) allows from server receipt. A device cannot claim minutes. A restart reopens the window (<= 1 h) only for an on-time reply still in flight; idle time across it earns nothing.
- FSRS reviews earn no credit in v1; the drill credits active minutes only.

## 8. Media (no Firebase Storage, nothing binary in RTDB)
- `IMG` = `{"url":"https://upload.wikimedia.org/...800px-....jpg","title","author","licence","licence_url","page_url","term"}`.
  Worker still downloads the thumbnail for the vision check but publishes the
  `thumburl` (`iiurlwidth=800`, query stripped; Commons also serves it from
  `thumb.wikimedia.org`, 960 px), `url` absent if unresolvable. `author`/
  `licence` plain text. Client loads only `upload.`/`thumb.wikimedia.org`,
  shows "author · licence" linked to `page_url` under every picture, uses the
  HTTP cache; on load failure shows attribution + link only. B3 verifies
  hotlinking on device (descriptive User-Agent).
- An `IMG` may hold a `crop` box: `[left,top,right,bottom]`, each from 0 to 1.
  The tutor picks the box when it checks the shot (2026-12-07).
  `tutor/crop.py` drops a box with a side of less than 0.1.
  The app then shows just that part of the same file.
  It draws that part on a light ground.
  The app puts a crop mark in the line that names the source.
  `CC BY-SA` asks us to mark each change, and that mark does it.
  With a bad box, the app shows the whole shot.
- `DGM` = `{"title","svg":"<svg ...>"}` inline, <=8 KB, <=2 per message;
  schemdraw output from the closed element set only, never model markup.
  Worker asserts no `<script>`, `<foreignObject>`, external `href`. Client
  renders with flutter_svg.
- `SHD` = `{"title","source"}`: a message has one or none.
  The model writes `source` in `GLSL ES 1.00`, in 4000 signs or less.
  It may use `u_resolution`, and `u_time` if it moves.
  It may use `u_mouse`: a drag on the square then moves it.
  `u_mouse` counts dots as `gl_FragCoord` does, and is `128, 128` at first.
  The app does not trust this text.
  `tutor/shader.py` checks its form and its size.
  The web app gives it to `shaderSource` of `WebGL` and to no other code.
  The phone app gives it to `glShaderSource` of `OpenGL ES` and to no other code.
  The app draws a square of 256 by 256 dots.
  The app frees `WebGL` or `OpenGL ES` when it has drawn a still one.
  It keeps them for one with `u_time` or `u_mouse` until it leaves the chat.
  If the code is wrong, the app shows the error and the code.
  If a device has none of the two, the app shows just the code.
- `FIG` = `{"title","x","y","axes","equal","params","items"}`: a message has one or none.
  `tutor/figure.py` checks it and drops each bad part.
  Then it tells the tutor why.
  The app draws it with its own code in `app/lib/figure/`.
  `contract/figure_expr_vectors.json` holds both sides to the same values.

```
x, y    [min, max]: the window
params  <= 4 sliders {"name","label","min","max","value"}; a name works in every coordinate
items   <= 40, each with only the fields its kind uses:
        {"kind","at":[[x,y]],"expr","expr_y","from","to","r","label","color","dashed","fill"}
kinds   plot (expr of x), path (expr, expr_y of t), point, line, arrow, polygon,
        circle (at, r), angle (vertex second), text, bar ([position, height])
```

`progress/draft` holds the tutor's text while the model writes it.
Only a turn that asks for no image fills it.
The image check may change the text of the rest.
`TURN_SCHEMA` puts `images` first, so the model picks each image first.
The worker adds only the new text, as `c0001`, `c0002`, and so on.
The worker starts a new `e{n}` when the text starts from scratch.
The app shows the top `n`.
The sent message takes its place when `busy` and `progress` go.
