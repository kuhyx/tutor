# The tutor shows you cards in a chat

This local tutor checks each card with its source.
Your phone runs the client: the `Flutter` app in `app/`.
On the PC, you load its web build at `127.0.0.1:8778/app/` (or `/`).
A `Firebase` relay (`DOCS-relay.md`) links the app to this server.
The server walks you through one card at a time in a Claude chat.
It drives Claude with `claude-agent-sdk` through the `claude` CLI.
You sign that CLI in, so the server needs no API key.
For each block that you learn, the server signs a row of earned time.
The server puts the minutes past the quota of a day in a bank.
It keeps 100 of them at most.
On later days, the live worker pays them out as `carry-<day>` rows.
`DOCS-contract-carry.md` sets the rules for those rows.

From `2026-12-14`, the year pace sets the quota for each day.
It asks `250 h` a year, and the gate and the prize use it.
Up to then, `earned_time` sets it by the week day (`15/30/50`).

We split this repo out of [`plc-lab`](https://github.com/kuhyx/plc-lab) and kept its git log.
So far, the tutor has one subject, `subjects/automation/`.
That deck shows how to keep PLC and OT gear safe.

## These steps run the tutor

```bash
scripts/setup_dev.sh   # it makes `.venv` with the tutor (in edit mode) and the test tools
./install.sh           # once: it installs tutor.service and turns it on (it starts at boot)
./run.sh               # it shows the desktop app (at 127.0.0.1:8778) and starts the server if down
./run.sh --no-open     # it starts the server if need be and prints just the URL
```

You never run the live server from the work tree.
`scripts/tutor_deploy.sh` puts a copy of a new release in `~/.local/lib/tutor-live/releases/`.
It tests it on a scratch port with a copy of this day's sessions.
It holds the switch until no chat turn is in flight.
Then it points `current` at the new release and starts `tutor.service` again.
The session reads its transcript and goes on from there.
`systemd/tutor.service`, from `install.sh`, runs `~/.local/lib/tutor-live/current` with the relay on.
`default.target` turns it on, and `systemd` starts it again when it fails.
So the phone finds the PC up and on line after a boot.
`scripts/tutor_launch.sh` starts just the deploy's scratch test server, in a `systemd-run --user` box.

- `~/.local/share/tutor` holds the sessions and the transcripts (`TUTOR_DATA`).
- `~/.local/share/tutor/ledger.json` holds the ledger of earned time.
- `~/.local/state/tutor/server.log` holds the server log.
- `~/.local/lib/tutor-live` holds the releases.
- `tutor.service` runs the `current` link there, so that path must not move.
- You have two PCs, and just one runs the tutor.
- `tutor-peer.service` shows the same tutor on the other PC.
  It also copies your minutes to that PC.
  That PC keeps a copy of the page in `~/.cache/tutor/peer-page`.
- `~/.cache/tutor/sandbox` holds the model's sandbox (`TUTOR_MODEL_SANDBOX`).
- If you set `TUTOR_DATA`, the tutor puts it in that folder.

## You can learn one subject with no `Firebase`

`scripts/local_tutor.sh` runs the same app and server on just your PC.
A local `RTDB` emulator takes the place of the `Firebase` store.
Your disk keeps all that you have learned.
Claude gets your cards, your chat and the files that it reads.

```bash
firebase setup:emulators:database            # once: it gets the emulator
scripts/local_tutor.sh ~/my-kit ~/my-source  # it starts the server and shows the app
```

The emulator needs `Java`, and you stop it all with `Ctrl+C`.
The first run builds the web app with the `Flutter` of `app/.fvmrc`.
The first folder is the kit: it holds your one subject.
The next folder holds the files that Claude may read in a chat.
The kit has these files:

- `subject.json` has the `id`, `title` and `goal` of the subject.
- `deck/` has the cards and a `manifest.json` that lists the themes.
- `profile.json` has the words for the tutor's rules (copy the one in `subjects/automation/`).
- `extra_rules.md` adds your own rules for the tutor, if you want some.
- `exam.json` adds a test at the end, if you want one.

The script reads the deck just once.
From then on, the kit keeps your cards in `data/`.

A card with the ID `exam-<id>` asks you the text of that `id`.
You write those texts in `questions`, and `about` tells what you must know.

```json
{
  "about": "The learner must explain the cache.",
  "result_file": "~/cache-exam.json",
  "questions": [
    {
      "id": "once",
      "question": "Why does a page load only once?",
      "cards": ["cache-once"],
      "points": {
        "keep": "The first call keeps the page.",
        "check": "The next call finds the page, so it does not load it."
      }
    }
  ]
}
```

You type each answer in your own words.
Claude counts the `points` that you made, and it hides the rest.
The code lets you pass when you made each point and said nothing false.
It writes each `id` that you passed to `result_file`.
Your other tools can read that file.

## The model does its work in a sandbox

The chat model may search the web, load a page, and run code.
It may start child agents too.
It gets Claude Code's local tools, with no asks for leave.
It can't use tools that act through your `claude.ai` sign in (`research.BLOCKED_TOOLS`).
It can't start child agents that run off this PC.
So `tutor/research.py` sets `bubblewrap` (`scripts/tutor_model_sandbox.sh`) as the SDK's `cli_path`.
The model sees `/usr`, a short list of `/etc` files, and a scratch home.
It may install tools there.
It never sees the data folder, ledger key, releases, repo, or `~/.claude`.
It gets its net through `pasta` (`passt`).
It can reach the web, but not the ports of this PC (:8778) or `X`.
It can't reach our own nets: an `nftables` fence (`scripts/tutor_model_netfence.sh`) sees to that.
It runs in the `pasta` space, and it blocks `RFC1918` and the `tailnet` (100.64/10).
It blocks link local nets, `IPv6` `ULA`, and each `IP` of this PC.
It lets port 53 through to the name hosts in `/etc/resolv.conf`.
`install.sh` installs `bwrap`, `pasta`, and `nftables`.
The model gets just a copy of the Claude key to sign in (`tutor/model_login.py`).
The host makes that copy fresh before each turn.
Each turn gets 90 seconds of tool time.
The tutor then turns down more calls and says what it has.
Card drafts, drills, and other model calls get no tools (`session.isolated_options`).

Now and then the sandbox fails its start.
The wrap script or the fence then puts its name on `stderr` (`tutor_model_netfence: ...`).
The tutor files the fault on the shared board of app errors (`tutor/model_fault.py`).
It writes the fault to the queue `~/.local/state/app-errors-spool/tutor.jsonl`.
The fault gets the kind `model.sandbox` and the repo `kuhyx/tutor`.
One top rank `notify-send` toast marks each streak of fails, till a call works.
The toast shows a sign to start again, and no words.
It files each other model fault as `model.error`, with no toast.
It files no fault when the API is down.
A scratch run (with `TUTOR_DATA` or `ANTHROPIC_BASE_URL` set) just logs its model faults.

## An agent runs the `Agent E2E` tests

`scripts/e2e_sandbox.sh` lets an agent click through the real web app.
It runs the real core and relay, but it won't touch live state.
It puts a copy of `~/.local/share/tutor` in a `mktemp` folder.
The copy has no ledger, a fresh device ID, and a throw out key.
The script writes a new ID in place of the live one.
The relay sends data to a local `Firebase` `RTDB` emulator, not the real store.
The tests take that emulator from the `firebase-database-emulator` jar in the cache.
The server takes a free port, and it never takes :8778.
Plain `HTTP/1.1` links the app to it and to the real store (never `h2`).
So Chrome's 6 links per host make the same cap as in real use.
The app holds 4 streams at most (`DOCS-contract` §9).
The test build (`app/tool/e2e/main.dart`) points the real code at the emulator.
It tags each button, so the drive script can find it by name.
The drive script (`scripts/e2e_drive.py`) runs Chromium through `--remote-debugging-pipe`.
It shows Chromium on the `Xvfb` screen `:97`.
It taps buttons and checks the emulator for the request, `live.card`, and first message.
It checks the trace of the tutor's words in `F3` and its `Thinking` box.
It saves the screens to `app/build/screens/e2e_<flow>_*.png`.
The tests make real model calls, and a turn can take more than 60 seconds.
It has high effort, thoughts, and up to 90 seconds of tool work.
So `F1`, `F3`, and `F4` each split their work in three calls.
`send` taps the app up to the request.
`wait` polls the emulator for up to 45 seconds.
Exit 75 means that the work still waits, so you call `wait` again.
`check` loads the app again and checks the end state.
Each command takes 60 seconds or less.
`DOCS-e2e-flows.md` lists the commands of `F1` to `F21`, and `DOCS-e2e-learn.md` the rest.

`DOCS-e2e-flows.md` also lists the flags that set up the sandbox.

## The deck holds the cards

`subjects/automation/deck/<topic>.json` holds one list of cards per theme.
`tutor.cards.TOPICS` lists those themes.
Each card has a `source`: the URL of the page we drew it from.
Each card has an `excerpt` from that page.
It quotes the page word for word, and it backs the answer.
A card may have `requires`: the IDs of the cards you must pass first.
Till then, the tutor keeps that card locked.
The tutor puts each answer in new words, and it quotes just the excerpt.
The app shows the excerpt with a link to its source.
`tutor.sources` loads each source once to `~/.cache/tutor/sources`.
It cuts the page to plain text (each PDF through `pdftotext`).
The check needs each excerpt to show up in that text.

You change cards in the `Edit cards` screen of the app.
That screen sends `card_edit` through the relay (`DOCS-contract-curriculum.md`).
It runs the same card checks, and it writes no change when one fails.
In a session, the tutor may also fix, add, or pull a card.
It does not wipe a pulled card; it holds it back.
It shows a note in the chat when it does so.
No one can change a card ID, and the tutor wipes no card.
You may ask the tutor to change the app: where it shows a hint.
It then sends the change to the board (`tutor/app_change.py`).
The board builds, ships and deploys it with no click from you.
The chat shows a note when the tutor sends it.
You change the deck JSON in the repo by hand.

### Pinned subjects use just your web links

You can put `https://` URLs in the text of a new subject.
Then the tutor draws the cards of that subject from those links.
This text shows a case: `Taste: https://paulgraham.com/taste.html https://paulgraham.com/ds.html`.
The plan step reads the head and first words of each page.
For each module, the model keeps each page that deals with it.
Each card quotes one such page (`tutor/curriculum/webpages.py`).
A page may not load, or it may have less than 1500 signs of text.
The tutor skips that page.
With no page left, it fails the draft.
The tutor looks up Wikipedia for a module that no link deals with.
A joined subject keeps the links of each module in a new place.
It keeps them in `subjects/<id>/pinned.json` (PC only), not in its text.

### Your other apps can add a subject and show it

The agent of such an app makes a subject without your help.
The app then shows that subject as a page of its own.
`DOCS-embed.md` gives the command and the code for both.

### Two models write the cards and lead the chat

`tutor/tiers.py` sets two tiers of model.
Opus 5.6, at `high` effort, writes the cards of each module.
It gives each card a path of asks.
That path holds the first ask, probes, hints, and a wrong view to watch.
It also holds what to state and a pass test.
Sonnet, at `high` effort, leads the session and drafts plans.
It also writes a card again when you ask for a change.
It reads the path of a card as a set of hints.
It leaves that path each time that you do.
The paths stay on the PC (`subjects/<id>/paths.json`), and the app never shows them.
When Opus is down, a new module fails, and `Approve` tries it again.

Each new or changed card must pass the card rules.
`tutor/curriculum/quality.py` holds those rules, and `DOCS-contract-redraft.md` lists them.
Each card asks one thing and tests one term.
No card asks a thing that you can't guess.
No card asks for taste or hides its point in vague words.
A card on math gives the rule in math form as its answer.
Short form cards and hard cards bring a trick to keep them in mind.
A list card needs one card for each part of the list first.
No card quotes the source word for word.
Each card keeps a plain front.
`DOCS-cardgen-lessons-product-and-design-taste.md` tells why the last three rules hold.

### The `redraft` step writes the cards again

`python -m tutor redraft start` drafts the cards of each module again with Opus.
It makes a backup first.
Each card that it can match keeps its ID, taught state, and due date.
`DOCS-contract-redraft.md` shows `status`, `report`, and the copy test run.

### The `merge-subjects` step joins subjects

`python -m tutor merge-subjects --into ID --title TITLE SRC SRC...` makes one subject of a few.
Those subjects must have no past yet.
`--dry-run` prints each change, and `--data DIR` works on a copy.
The tool moves the source subjects to `backups/merge-<time>-<ID>/`.
It leaves an `UNDO.txt` file there (`DOCS-contract-merge.md`).

### The `reshape-subject` step gives a subject other modules

`python -m tutor reshape-subject ID --plan FILE` cuts a subject into the modules that `FILE` lists.
The tool keeps each card with its ID, its past, and its due date.
`--dry-run` prints the new shape, and `--data DIR` works on a copy.
`--cards-from COPY` adds the new cards that you made in a copy.
The tool puts the old files in `backups/reshape-<time>-<ID>/`.
`UNDO.txt` there shows how to go back.
`tutor/curriculum/reshape.py` shows what `FILE` holds.

## Tasks make you use what you learned

Cards teach what the source of a module says.
Tasks make you use it.
The weight sign on a module starts one task.
You find it on the Plan screen, or at `/practice/<subject>/<module>`.
Each task takes one of three kinds (`DOCS-contract-practice.md`).

- `Scenario` gives you a real case, like a `PR` to check.
- It may ask you to guess a job's time, or pick a design.
- You say what you would do and why.
- The tutor then weighs your words with the cards and source of the module.
- `My code` does the same with one of your git repos in `~/src` (`TUTOR_PRACTICE_ROOT`).
- `Lab` gives you a `Python` test that you edit and run.
- It runs the test in the `code_runner` sandbox, with `numpy` on hand.
- You then tell what the code did and why.

`DOCS-contract-practice.md` sets what the PC may read and what the sandbox lets in.

A task gets a pass once your answer meets each test of the task.
The badge on the weight sign counts the tasks that you passed.
The PC keeps the tasks in `<data>/practice/`.
They write no cards, no log rows, and no earned time.
A draft run also makes a card with a short case.
It asks how to act, design, check, choose, or guess a job's time.

## The tutor has a plan for when Claude fails

**The worker drafts cards in stock.**
While Claude is up, the worker stocks one module of cards for read mode.
It checks each minute when no chat turn is in flight.
It drafts the next locked module of each subject used in the last 7 days.
The worker keeps that module locked (`DOCS-relay.md`, `Curriculum`).

**Free and local models get more rules.**
A chat with a free model (OmniRoute) gets more rules.
The tutor puts them at the end of its system prompt.
A turn with a local model gets them too, when Claude is down (`tutor/weak_model.py`).
Code then sets right what it can.
It turns an empty `check` to `null`.
It drops a grade that has no live check.
It keeps a pass of a check that failed first.
A pass of the check by a free or local model ends the card.
Tutor rows hold `backend: claude|free|local`.
These models mark each card they taught as `unchecked` (`src` free or local).
Claude checks that card again in the next session.
`python -m tutor backfill-local [--write]` marks the old local cards the same way.
A free turn may give no good text in the right form.
The tutor then asks the model again (`tutor/free_schema.py`).
If that fails too, the app shows the `free-unavailable` screen to try again.
The tutor files no fault on the board then.
`DOCS-free-model-review-2026-12.md` checks the sessions of 2026-12-02 and 2026-12-03.

## The tutor guards one step of the night chain

`DOCS-evening-gate.md` shows the tutor step of the night chain.

## These terms let you use the code and cards

- We put the code out on the `MIT` terms (`LICENSE`).
- We put the card text out on the [`CC BY-SA 4.0`](https://creativecommons.org/licenses/by-sa/4.0/) terms.
- We chose those terms, since we quote a lot of excerpts from Wikipedia.
- Each other excerpt makes a short quote that names its source.
- The one who wrote each such quote still owns it.
