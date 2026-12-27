# The PC takes in phone work

The phone runs its own tutor when the PC is off.
The PC reads that work later.
`tutor/relay/phone_intake.py` does this job.
The PC starts one round each minute.
A new write in `phone/` starts a round at once.
A `session_resume` call starts a round first.

The PC reads only the sealed part of a node.
It drops a node with no `_e2e`, and logs it.

## The PC joins subjects

The phone writes one node at `phone/{dev}/subjects/{subject}/{ulid}`.
The node holds one set of edits.
The PC takes subjects before it takes sessions.
`tutor/phone/units.py` tells both sides what a change is.

- The PC makes a new subject.
- The PC takes a part that only the phone edits.
- The PC keeps its own part when both sides edit it.
- The PC adds new cards, and other new parts.
- The PC takes a new `status` only for a later step.

The PC keeps a `review_only` subject as it is.

The PC saves a clash in `subjects/{subject}/conflicts/{ulid}.json`.
The PC also adds one `feedback` row.

The PC writes its answer at `phone/{dev}/taken/{ulid}`.
The answer holds `rev`, `conflict` and `at`.
The PC sends `rev` 0 when it cannot use a set.
The PC saves each set name in `phone_subjects.json`.
The PC takes each set only once.

## The PC pays the time

The phone writes lines at `phone/{dev}/sessions/{sid}/l00001`.
The PC writes `n` at `phone/{dev}/taken/{sid}`.
`n` counts the lines the PC has read.
`refused` counts the lines it did not take.
The PC keeps those lines in `phone_refused/`.
The PC adds one `feedback` row for a lost turn.
The PC pays each minute only once.

Each line has `mono` and `boot`.
The PC pays a gap only up to the `mono` time.
The PC adds 5 seconds to that time.
The PC pays no gap between two `boot` values.
The PC pays no gap if a line has no `mono`.

The phone may still run a session.
The PC adds no turn to such a session.
The phone must first stop it or hand it to the PC.

## The PC has these gaps

A phone may never give a session to the PC.
The PC then adds no turn to that session.
A slow phone clock can count one minute twice.
This needs the PC in use at the same time.

## The PC sends `phone/profile`

The PC writes `phone/profile` when a file `profile.json` is new.
The node holds `v`, `sha` and `profile`.
