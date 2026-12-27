# The phone runs the tutor

The phone needs this server when it can not reach the PC.
The app `claude-phone` runs the script `scripts/phone_backend.sh`.
The file `DOCS-contract-phone-intake.md` shows the PC side.

## The app starts the server

The script reads three values that the app sets.
The app puts the key of this start in `PHONE_BACKEND_TOKEN`.
The app puts the port on `127.0.0.1` in `PHONE_BACKEND_PORT`.
The app puts the link to the small model in `PHONE_MODEL_URL`.
The script prints the line `BACKEND_READY` when the server takes calls.
It builds `.venv` new only when the lock files change.

## The server checks the key

Each call needs `Authorization: Bearer <token>`.
The server sends 401 when a call lacks it.
Each page, sound and image needs it too.
The server keeps the key out of its logs.

## The server takes these calls

The call `POST /api/phone/login` sets the key for the cloud store.
The app sends `v`, `database_url`, `namespace` and `expires_at_ms`.
It also sends `key` or `passphrase`.
The call `GET /api/phone/status` shows what waits and who would help.
The server puts a code in `error` when a sync fails.
The server sends `wrong_passphrase`, `locked`, `login_expired` or `sync_failed`.
Its `refused` counts the lines the PC did not take.
The call `POST /api/phone/handover` gives the live chat to the PC.
It sends 409 while the model still writes.
The calls `GET` and `PUT /api/phone/node/{path}` reach the tree of the phone.

## The phone lacks some tools

Some calls need files or tools on the PC.
Chats with a free model need the PC too.
Drills need the PC: drill picks would earn time.
The server sends `needs_pc` for both.
The phone lacks the key that signs the time you learn.
The PC has that key and signs the time.

## The phone sends its work

The phone seals each part, so each part has `_e2e`.
It puts lines in `phone/{dev}/sessions/{sid}/l00001`.
It puts edits in `phone/{dev}/subjects/{subject}/{ulid}`.
Each line has `mono` and `boot`.
The field `mono` counts the seconds since the phone came on, with sleep.
The field `boot` names one run of the phone.
It can hold the name of one server start.
The PC pays no more time for a gap than `mono` shows.

## The phone clears its work

The PC writes two counts to `phone/{dev}/taken/{sid}`.
The field `n` counts the lines the PC has read.
The field `refused` counts the lines the PC did not take.
The phone clears a node only when `n` counts all its lines.
The phone keeps a node when `refused` is more than 0.

## The phone marks its work

The phone adds `phone` to each `taught` and `checked` event.
The PC sees a card with this mark as not checked.
The PC does not count the module as done.
The bar does not count the card.
The PC can check the card and clear the mark.
The PC can teach the card and clear the mark.
The phone skips a chat that the PC has.
