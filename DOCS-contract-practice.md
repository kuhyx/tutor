# Practice over the relay (v1, 2026-12-04)

Cards teach what a module's sources say; practice makes kuhy use it. A
practice task belongs to one module of any subject and is one of three kinds:

- `scenario`: a concrete situation (a PR to review, an estimate to give, a
  design to choose, a manager to answer). kuhy says what he would do and why;
  the tutor judges it against the module's sources.
- `own_code`: the same, on one of kuhy's own git repos. The worker reads the
  repo on the PC (read-only, below); the model only ever sees text.
- `lab`: a runnable Python experiment (numpy allowed). kuhy edits the starter,
  runs it in the `code_runner` sandbox and explains what the output shows.

Binding for the worker (`tutor/practice/`, `tutor/relay/practice*.py`) and the
app (`app/lib/practice/`, `app/lib/ui/practice/`). Same envelope, `chat` lane
and done-map as `DOCS-contract.md` §4. The id field is `practice_id` (12
lowercase hex, minted by the worker), never `session`.

| kind | body | result `data` |
|---|---|---|
| `practice_open` | `{"subject","module","kind","repo"?,"new"?}` | Open |
| `practice_turn` | `{"practice_id","text"<=8000,"attach"?}` | Turn |
| `practice_run` | `{"practice_id","code"<=8000}` | Run |

`practice_open` calls the model only when it writes a new task;
`practice_turn` always calls it once; `practice_run` never does.

## Field rules (violations are `bad_request`, nothing written)
- `subject`, `module`: ids; the subject's plan must hold the module and the
  module must have a live card.
- `kind`: `scenario | own_code | lab`.
- `repo`: a repo name (below), only with `own_code`.
- `new`: bool. `true` writes a new task even when one is open; the open one
  becomes `skipped`.
- `practice_id`: `[0-9a-f]{12}` and a stored task.
- `attach` (only on an `own_code` task): `{"repo","path"}` (a tracked file)
  or `{"repo","commit"}` (`[0-9a-f]{7,40}`); refused unless the reader below
  accepts it.
- `code`: only on a `lab` task.

## Open
Resumes the newest `open` task of (subject, module, kind), else writes one.
`own_code` with no open task and no `repo` writes nothing and returns
`{"needs_repo":true,"repos":[Repo]}`.

```json
{"practice_id":"0a1b2c3d4e5f","subject":"s","module":"m","module_title":"T",
 "kind":"lab","repo":null,"status":"open","task":Task,"thread":[{"mine","md"}],
 "code":"...","last_run":Run|null,"files":["path"],"passed":2,"repos":[Repo]}
```

- `Task` = `{"title"<=80,"brief_md"<=2500,"criteria":[<=4 strings],"starter"}`;
  `brief_md` lists the work as steps.
  Each step names its minutes first, as in `1. (10 min) ...`.
  Each step has a cap of `15` minutes (`mock_blocks.BLOCK_MINUTES`).
  Each step leaves a note that you can build on next day.
  The full task may take more than that.
  `task.steps_wrong` checks this rule, and the model writes a bad draft again once.
  If the second draft is bad too, the app gets `worker_error`.
  A `lab` gets a `Python` `starter`, and other kinds get `""`.
  `code` holds your last run code, or the `starter`.
- `files`: the paths the task writer attached (`own_code`, <= 3).
- `passed`: passed tasks of this module, every kind. `repos`: newest commit
  first, <= 30. `Repo` = `{"name","last":"YYYY-MM-DD"}`.
- The writer may answer that the kind does not fit the module (a `lab` on
  an essay about politics): nothing is stored and the result is
  `{"unfit":"<one sentence, content>"}`; the app shows it as a tutor bubble.

## Turn
```json
{"reply_md":"...","verdict":"pass|not_yet|none","status":"open|passed",
 "attached":{"repo","path"|"commit","chars"}|null,"passed":3}
```
- `verdict`: `pass` once the answer meets every criterion (the status turns
  `passed`, sticky); `not_yet` names what is missing; `none` for a question or
  a turn that is not an attempt. Talk may go on after a pass.
- The prompt holds the task, the module's cards and source texts, the
  attached files, the last run and the newest 12 thread entries.

## Run (`lab`)
`{"ok","returncode","timed_out","ms","stdout","stderr"}` (each stream's tail,
<= 4000 chars). `code_runner.run_script`: `/usr/bin/python3`, no network,
read-only `/usr`, 30 s, 1 GiB. A sandbox that cannot start is `worker_error`.
The run and its code are stored; the next turn sees them.

## Material
The module's live cards (front, back) and the text of up to 2 of its sources
(the most cited; `sources.page_text`, <= 2500 words each). For a pinned
subject those are the learner's own pages, e.g. a blog's posts.

## Repos (`tutor/practice/repos.py`)
- Root `$TUTOR_PRACTICE_ROOT`, default `~/src`. A repo is a direct child
  directory with `.git`, name `[A-Za-z0-9][A-Za-z0-9._-]*`, resolved inside
  the root. The tutor's data dir is never one.
- Only `git ls-files` paths, never one matching `DENY` (`.env*`, `*secret*`,
  `*credential*`, `*.pem`, `*.key`, `id_rsa*`, `*firebase_local*`, `*.lcov`),
  never a binary (a NUL in the first 4 KB). A file or a `git show --stat
  --patch` of a commit (denied paths excluded) is cut at 12000 chars.
- The task writer sees: the newest 15 commits, <= 300 tracked paths and the
  README's first 1500 chars, and picks <= 3 files, kept in the task (<= 30000
  chars together).

## State
`<data>/practice/<practice_id>.json`: `subject, module, kind, repo, status
(open|passed|skipped), task, thread (newest 40), files {path: text}, code,
last_run, created_ms, updated_ms, passed_ms?`. PC-only; never published, no
event-log rows, no cards, no earned-time credit (v1).

## Drafting (A on every card)
The interrogation path writer (`curriculum/paths.py`) makes the opening
question a short concrete scenario when a card is about how to act, design,
review, estimate or decide, rather than asking for the claim back.
