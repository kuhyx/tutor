# The relay when Claude is out: outage, the drill and read mode

Split from `DOCS-relay.md` (its "Claude unavailable" section, kept under
the 15000-byte cap); `tutor.outage`, `tutor.drill`, `tutor.read_mode`.

- An outage is read from typed SDK fields, never prose: a `RateLimitEvent`
  with `status` `rejected` (its `resets_at`), an API error's HTTP status (429
  `rate_limit`, any 5xx `overloaded`), or `AssistantMessage.error`
  `server_error` / `terminal_reason` `api_error` with no status (`network`).
  A turn that answered is never one. Overloaded / network are retried once in
  `TutorSession`; what still fails is appended to `unavailable.jsonl`.
- Result `{"ok":false,"code":"claude_unavailable","retry":false,"reason",
  "resets_at":<unix s, the window's end>,"error"}`; HTTP `/api/*` answers the
  same fields with 503.
- The local model (Ollama `qwen3:30b-a3b-instruct-2507-q4_K_M`,
  `tutor.local_model`) answers while Claude cannot: an open window spawns no
  CLI, and a call that hits the limit is asked again locally.
  - Study session (`tutor.local_session.FallbackSession`, also `/api/*`): the
    same turn schema, with the session's history as text. A local turn never
    sets `card_done`, `concepts_mastered` or `card_edits`; kuhy taps Next.
    Claude's first prompt after the limit resets leads with the local turns.
  - `TUTOR_LOCAL_MODEL_URL` moves Ollama; the e2e sandbox sets a dead port
    (`E2E_LOCAL_MODEL_URL` overrides), so its outage flows see it down.
  - `modelcall.ask_or_local`, for answers code checks or kuhy confirms: the
    coach's turns (6 tries; code lines and extra questions cut out), its exit
    grade and `lc_cards` matches (`lc_open` returns `model`), `sql_hint`,
    `sql_generate` (the engine runs it), `sql_lesson_turn`, `rework_turn`
    (its cards' `source` mark ends ` (<model>)`).
  - Card and plan drafting stay on Claude and wait for the window to close.
- Only when Ollama is down too (`local_model.ready`) do `session_start`,
  `session_resume`, `message`, `next` and `follow_up_open` fail fast with
  `claude_unavailable` (no CLI spawned) and the app opens the drill.
- `drill_next` `{"subject":slug|null}` -> `{"prompt_id":ulid,"card":{"subject",
  "id","front"},"options":[str x<=4],"today":{"active_min","credited_min"},
  "unavailable":{"until","reason"}|null}`, or `{"empty":true}` with no taught
  card. Taught = the fold's, plus `progress.json` `cards_done` for
  `automation`; oldest due first (a retained due card before any, the
  retained gate); distractors are other backs of the topic,
  then the subject, ordered by a hash of the prompt id.
- `drill_answer` `{"prompt_id":ulid,"choice":int}` -> `{"correct",
  "answer_index","back","excerpt","source","minute_credited","today"}`. One
  prompt is open; answered, replaced or lost on restart -> `unknown_prompt`.
  A pick appends one `review` (`r` 3 / 1, `rev`, `dur_ms`, `"src":"drill"`,
  the worker's dev) that the sync pushes to `log/{worker}`. It schedules
  (FSRS) and feeds `good` but never makes a card `reviewed` (curriculum §6). Shown -> pick is a learner gap on
  the tutor's clock (right or wrong, within `REPLY_TIMEOUT`, none under 3 s);
  minutes go through `credit_units` as session `drill-<id>` (one per day),
  daily cap only. Its log: `drill/<session>.jsonl`, not `sessions/`.
- `read_next` `{"subject":slug|null}` -> `{"prompt_id":ulid,"card":{"subject",
  "id","module","front","back","excerpt","source"},"today","unavailable"}`, or
  `{"empty":true}` (`tutor.read_mode`, read mode: new cards with no model).
  The card is the first untaught one `pick.untaught` yields (open, unlocked
  modules not refused by C3; not suspended, flagged or held by `requires`),
  subjects in name order; the module gate is ignored. Curriculum subjects
  only (not archived, a plan); the unmigrated deck is never read. Held by
  the retained gate: `{"empty":true,"retained_due":n}`.
- `read_rate` `{"prompt_id":ulid,"rating":"got_it"|"again"}` -> `{"rated",
  "minute_credited","today"}`. Writes, 1 ms apart (the fold orders by
  `(at, eid)`): `taught` (session `read-<id>`, one per day), `unchecked`
  (`"src":"read"`), and for `again` a `review` `r` 1 with no `src` (due in a
  day, not two; `contract/fsrs_vectors.json` "unchecked: read mode again").
  One prompt is open, as for the drill (`unknown_prompt`). Pay is the drill's
  (`tutor.model_free_pay`: learner gap, none under 3 s, `credit_units`), rows
  tagged `subject` + `module` with no `activity` (a lesson minute). Neither
  kind is gated on Claude. Its log: `read/<session>.jsonl`.
