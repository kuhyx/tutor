# Tutor contract: RTDB relay, sessions, media (v1)

Binding for B1 (relay worker, Python), B2 (curriculum engine, Python), B3
(Flutter client). Curriculum/cards/FSRS/unlock: `DOCS-contract-curriculum.md`.
Change this file first, then code. All times unix **ms** unless named `_s`.

## 1. Actors, where truth lives
- **worker**: the PC Python process (`python -m tutor worker`); headless; owns
  claude-agent-sdk, clock, ledger. One per PC.
- **client**: Flutter (Android; desktop = web build in Chrome `--app`). Never
  computes credit, never calls the model.
- **device id**: uuid4 persisted per install, never `pc`/`phone`. Worker:
  crdt_sync `load_device_identity(~/.local/share/tutor/device_id)`; Flutter:
  shared_preferences (Android) / IndexedDB (web).

| Record | Canonical | RTDB | Writer |
|---|---|---|---|
| transcripts, clock, credit | PC `sessions/<sid>.jsonl`, `ledger.json` | projection `sessions/`, `session_index/`, `stats/` | worker |
| subjects, plans, cards | PC `subjects/<subj>/` | projection `subjects/` | worker |
| reviews, flags, taught | RTDB `log/` (append-only) | canonical; worker mirrors to `log.jsonl` | each device, own subtree |
| requests | RTDB `requests/` (transient) | queue | client `req`; worker `claim`,`result` |
| prefs, archived, feedback | RTDB | canonical (feedback drained) | client |

Local jsonl write is the commit point; every RTDB projection write after it is
an idempotent re-publish. On startup the worker re-publishes any
session/subject whose RTDB `rev` < local `rev` (covers crash between the two).

## 2. Auth and transport
- DB `https://kuhy-syncs-default-rtdb.europe-west1.firebasedatabase.app`, REST
  only (no SDK), `?auth=<idToken>`. Google sign-in only.
- Worker: `FirebaseTokenProvider(api_key, credential_store_for("tutor"))` ->
  `~/.config/tutor/firebase_auth.json`, seeded by crdt-sync `tool.seed_session
  --app tutor` (see `DOCS-relay.md`). Never `firebase_client_for` nor
  `FirebaseSyncClient`: `id_token()` + own REST/SSE (`tutor/relay/rtdb.py`).
- Flutter: copy todo `lib/sync/` (`firebase_client.dart`,
  `google_sign_in_backend.dart`, google_sign_in 7.2.0). Keep the `expectedUid`
  guard (wrong Google account silently signs up a 2nd user); the expected uid
  comes from local config (`~/.config/crdt-sync/firebase.json`), never
  committed (public repo). `on Object` around sync (ArgumentError from
  `Uri.base`). "Connected" = stored session, not the account marker.
- Rules unchanged (shared DB; whole tree r/w for sync uid). No `.indexOn`
  added => only `orderBy="$key"` queries. Writer ownership below is a
  convention enforced by worker input validation.
- Conditional write: GET with header `X-Firebase-ETag: true` -> `ETag` header;
  PUT/DELETE with `if-match: <etag>`; **412** = lost race (body = current
  value, new ETag). Not available for PATCH.
- Streaming: `Accept: text/event-stream`; events `put`/`patch`
  `{"path","data"}`, `keep-alive`, `cancel`, `auth_revoked` (reconnect, fresh
  token). Every (re)connect resends the full snapshot of the path => listen
  narrowly (§9).
- Server time: `{".sv":"timestamp"}`; PUT response body has it resolved.

## 3. Layout (root `/tutor/v1-e2e`, sealed: §12)
```
meta                    {"schema":1,"min_client":1}                    worker
rev                     {"catalog":42,"stats":7}  bumped on change     worker
presence/workers/{dev}  heartbeat (§5)                                 worker
presence/clients/{dev}  {"platform":"android","app":"1.0.0","seen":sv} client
uploads/{ulid}/c0001..    base64 text chunks of one image (focus_evidence file)  client; worker deletes
live                    {"session":sid,"subject":"automation","card":"ld-x","since":ms} | null
requests/{rid}/req|claim|result                                        §4
sessions/{sid}/meta|msgs/{m0001}|receipts/{r0001}|user|progress        §6
session_index/{sid}     history row (§6)                               worker
subjects/{subj}/meta|plan|cards/{cid}|concepts                         curriculum doc
log/{dev}/{eid}         append-only events                             curriculum doc
prefs                   {"current_subject":"car"}                      client (LWW); worker after a merge
stats                   {"today":{...},"days":{"2026-10-12":{...}}}    worker
feedback/{fid}          developer report (§6)                          client; worker drains
```
IDs: `rid`,`eid`,`fid` = ULID (26 ch Crockford, device clock, sortable,
offline). `sid` = `YYYYMMDD-HHMMSS-xxxx` (unchanged, PC local). subject /
module / card ids: words of `[a-z0-9ąćęłńóśźż]` joined by `-`, NFC only, <=48 chars
(`contract/slug_vectors.json`). Message/receipt keys `m%04d`/`r%04d`, never bare
numbers (RTDB turns them into arrays). Free text (concept names) never a key: arrays
only. Client refuses to run if `meta.schema` unknown or `min_client` > own version.

## 4. Requests (relay protocol)
Client PUTs **only** `requests/{rid}/req` (a retry never clobbers claim/result):
```json
{"kind":"message","dev":"<uuid>","created":{".sv":"timestamp"},
 "sent_at":1791731346000,"body":{"session":"20261012-170448-5b71","text":"..."}}
```
`sent_at` = client time of the **first** Send press; retries keep it.

Worker streams `requests` (kept small by GC). Per rid, in key order:
1. Done-map (`requests_done.jsonl`, 30 d) has rid -> re-PUT result; no model call.
2. Claim: GET `claim` w/ ETag; claimable if null, or `lease_until` < now and no
   `result`. PUT with `if-match`:
   `{"by":"<worker dev>","lease_until":ms,"attempt":1,"phase":"claimed","at":ms}`;
   412 -> skip.
3. Lease 300 s (model turn <=240 s + image check); renew every 60 s via
   if-match PUT; `attempt` > 3 -> result `gave_up`.
4. Phases (in `claim`, mirrored to `sessions/{sid}/meta.busy`):
   `claimed -> thinking -> images -> checking_images -> publishing`. **The reply
   never streams**: image check + picture guard rewrite the draft, streaming would
   show sentences later withdrawn. The model's thinking and tool calls do: `progress` (§6).
5. Commit locally (jsonl + done-map), publish projection, then PUT `result`:
   `{"ok":true,"at":ms,"data":{...}}` or
   `{"ok":false,"at":ms,"code":"not_live","error":"session is not live","retry":false}`.
6. GC: DELETE requests whose result is >24 h old; done-map keeps dedupe.
`retry:true` (`model_error`) = resend as a NEW rid, same `sent_at`. More: `DOCS-relay.md`.

Lanes: `chat` (session kinds) and `build` (subject/plan/card kinds) are
separate serial queues; within a lane a later rid never overtakes an earlier one. For `message`, `rid` is the engine's `msg_id`.
Client: after PUT, follow `requests/{rid}` until `result`, show phase (one
`requests` listen ranged `orderBy="$key"&startAt="<oldest followed rid>"`
serves every request in flight, §9). On
network error re-PUT the same `req` (same rid, same `sent_at`), never a new
rid. Requests may queue while the PC is offline; served when it is back.

The desktop page does not send its own `PUT` of `req`.
It posts the same `req` to its own server at `/api/relay/{rid}`.
The server writes it to `RTDB` and queues the rid at once.
The server skips the wait for its own stream to show the write.
On a code that is not 202, the page sends the `PUT` as it did.
The page then tracks `requests/{rid}` the same way.
A page's `PUT` once lost 90 `s` with no free link to `RTDB` (§9).

A failed `result` also carries `kind` (how it failed, drawn as a glyph; not the request `kind`): `DOCS-relay-kinds.md`.
Error codes (extra fields flat in the result node, `DOCS-relay.md`): `bad_request` (unknown kind, bad id, oversize), `not_live`, `session_live` (stop the live session first), `locked` (+`subject_id`, `subject_title`, `gate_cards`?, `next`: `review_module` +`module`, `module_title` | `reviews_due` +`due_at` | `none`),
`no_card_left` (+`subject_id`, `subject_title`, `due_in_subject`, `writing`, `gate_cards`, `gate_unchecked`, `next`: `review_module` +`module`, `module_title` | `reviews_due` +`due_at` ms | `none`), `unknown_card`, `plan_conflict`, `edit_refused`, `model_error`, `claude_unavailable` (+`reason`, `resets_at`), `unknown_prompt`, `gave_up`,
`worker_error` (`DOCS-relay.md`). `error` is shown, except for `locked`/`no_card_left`: the app acts on the fields (non-empty `gate_cards`: it opens that review at once, curriculum §6). Tracebacks stay in the log.

### 4a. Machine codes beside the sentences

The app is text-free: a glyph per machine code, the sentence only spoken. Every
vocabulary, closed and additive: `DOCS-contract-codes.md`.

| kind | body | result `data` | lane |
|---|---|---|---|
| `subject_new` | `{"text":"I want to learn how a car works"}` <=2000 ch | `{"subject":"car"}` (plan drafted) | build |
| `plan_revise` | `{"subject","plan_rev":3,"comment":"less history"}` | `{"plan_rev":4}` | build |
| `plan_edit` | `{"subject","plan_rev":3,"modules":[module...]}` | `{"plan_rev":4}` | build |
| `plan_approve` | `{"subject","plan_rev":4}` | `{}` | build |
| `subject_finish` | `{"subject","choice":"go_deeper"\|"review_only"}` | `{"plan_rev":5}` or `{}` | build |
| `module_pregenerate` | `{"subject","modules":["b",...]\|"all"}` draft locked modules' cards ahead; study still waits for `requires` (curriculum §2) | `{"queued":["b"]}` | build |
| `card_edit` | `{"subject","card":"ld-x"\|null,"module","front","back","source","excerpt","requires":[]}`; also `card_restore` / `card_remove` `{"subject","card"}`: the Editor's Restore of a tutor- or Editor-removed card (puts its `requires` back; an older unrecorded Editor removal is only un-suspended) and Remove of a tutor-added one (curriculum §3) | `{"card":"ld-x","rev":2}` (undo: `{"card"}`) | build |
| `session_start` | `{"subject":"car"\|null,"card":"..."\|null,"module":"..."?,"resume":bool?,"device"?,"lift_cap":bool?}` (null card = next open; `module` (C4, the `/learn/<subject>/<module>` route; needs a subject and a null card, else `bad_request`) = that module's open session, else its next untaught card: `DOCS-contract-theory-phase.md` "C4"; `device` as for `message`, shapes the opening turn; `lift_cap` is an older app's flag for the removed daily cap: accepted, ignored) | `{"session":sid}` | chat |
| `session_resume` | `{"session":sid,"device"?}` (device validated only: no model turn) | `{"session":sid}` | chat |
| `message` | `{"session":sid,"text":"...","device":"phone"\|"desktop"?}` <=8000 ch; no device = desktop, other values `bad_request`; phone: typos ignored, short answers, one question (prompt rule 13); text `Hint` gets a hint, never credit | `{"msg":"m0012"}` | chat |
| `next` | `{"session":sid,"device"?}` (next_card+stop, starts new on `device`) | `{"session":newsid}` | chat |
| `stop` | `{"session":sid}` | `{}` | chat |
| `follow_up_open` | `{"session":sid}` reopen a session whose card was done there, for follow-up questions (`DOCS-relay.md` "Follow-ups"); another live session -> `session_live` | `{"session":sid}` | chat |
| `card_done` | `{"subject","card","done":true}` manual override | `{}` | chat |
| `drill_next`, `drill_answer`, `read_next`, `read_rate` | the model-free drill and read mode (new cards), `DOCS-relay.md` "Claude unavailable" | | chat |
| `focus_status`, `focus_event`, `focus_create`, `focus_update`, `focus_end` | focus projects, `DOCS-contract-focus.md` (`focus_event` `card`: a graded check-in card, a tutor heartbeat) | | chat |
| `anki_status` | `{}` (credits new Anki reviews first; idempotent) | `{"credited_today_min","eligible_today_min","last_sync_at":s\|null,"unavailable":{"until":s,"reason"}\|null}` | chat |

One live session at a time; message for a non-`live` session -> `not_live`,
client offers Continue (`session_resume`, replaces `resume_latest`, re-primes
from transcript; previously live session is not stopped). `advance_s` never
on the wire (worker CLI only). History "Repeat" = `session_start` with that
card. Home Continue = `resume:true`: the subject's live session, else its newest session if unstopped with its card untaught (or taught there), else next open card.

## 5. Presence
- Worker every 30 s PUTs `presence/workers/{dev}` (each beat measures skew):
  `{"host","pid","version","started":ms,"beat":{".sv":"timestamp"},"lanes":{"chat":rid|null,"build":rid|null},"skew_ms":12}`;
  DELETE on clean exit.
- Client streams `presence/workers` while foregrounded; "PC offline" when no
  put/patch for **75 s** on the client's **monotonic** clock (never compare
  `beat` with device wall clock). Connect snapshot = "checking" until next beat.
- Offline: chat/plan/subject actions show a cloud-off cue (spoken: "PC
  offline: replies wait; reviews still work"). Reviews and flags keep working.

## 6. Session projection (worker-written except `user`)
In `DOCS-contract-session.md`.

## 7. Credit honesty (worker only)
In `DOCS-contract-session.md`.

## 8. Media (no Firebase Storage, nothing binary in RTDB)
In `DOCS-contract-session.md`.

## 9. Budgets (Spark: 10 GB/mo download, 1 GB stored, 100 conns, shared)
Tutor target <=1 GB/month download, <=50 MB stored. Caps: message 8000 ch;
tutor message <=24 KB incl. SVG (`trace` has its own caps, §6); card <=2 KB; plan <=48 KB (a merged subject; DOCS-contract-merge.md); feedback 4000 ch.
Client streams only while visible: `live`, `presence/workers`, `rev`,
`sessions/{sid}` (one listen: meta, msgs, progress), `requests` ranged from
the oldest rid in flight; never the `/tutor/v1`, `sessions`, `subjects` or
`log` roots. **At most 4 streams at once** (2026-10-20): RTDB answers over
HTTP/1.1 only, a browser holds 6 connections per host and every stream keeps
one, so a 6th stream left a Send's PUT no socket. `rev` closes while a
request is followed (its reopening snapshot emits any move meanwhile), so a
Session holds `presence/workers`, `live`, `sessions/{sid}` and `rev` or
`requests`; `app/test/ui/stream_budget_test.dart` counts them per screen
state. Reconnect cost: the whole session, msgs ~30 x 2 KB = 60 KB + meta
~1 KB + progress append-only <=~12 KB/turn (the per-msgs `startAt` resume,
verified 2026-10-12 to work on SSE, is given up for the connection);
presence ~0.3 KB.
Catalog: GET `subjects/{s}` only on a `rev.catalog` move (167 PLC cards ~90 KB
once); `rev` = ONE shared listen, closed while hidden; Plan/Editor refetch per
move, Home only on top. Log: GET `log/{dev}?orderBy="$key"&startAt="<last eid>"`
per device (shallow first), ~150 B/event. 1 h chat/day ~2-5 MB/device/day, <0.2 GB/month.

When a screen hides a Session, that Session shuts `live` and `sessions/{sid}`.
The top Session keeps its own.
Two Sessions once held 7 streams (2026-12-13).
Each Send then lost up to 90 seconds.

## 10. Security
Repo, RTDB, model and client rules: `DOCS-contract-security.md` §10.

## 11. Migration
The one-off A2/B migration (`python -m tutor migrate`): `DOCS-migration.md`.

## 12. End-to-end encryption (2026-11-12)
The sealed `tutor/v1-e2e` tree, its units and its migration: `DOCS-contract-security.md` §12.
