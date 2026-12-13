# The desktop page asks its own server

The page on the PC asks its own server, not Firebase.
So a Send and the tutor's answer need no link to `RTDB`.
`DOCS-contract.md` holds the rest in §4 and §9.

## The page sends each ask to its server
The desktop page does not send its own `PUT` of `req`.
It posts the same `req` to its own server at `/api/relay/{rid}`.
The server writes it to `RTDB` and queues the rid at once.
The server skips the wait for its own stream to show the write.
On a code that is not 202, the page sends the `PUT` as it did.
The page then tracks `requests/{rid}` the same way.
A page's `PUT` once lost 90 `s` with no free link to `RTDB` (§9).

The server keeps a copy of all it writes (`tutor/relay/local_first.py`).
Each write lands in the copy first, then in `RTDB`.
A queue holds the write while `RTDB` is out of reach.
One task sends the queue, first write first, once `RTDB` is back.
The server claims the page's rid with a plain write, not an `ETag` race.
No one else can hold that rid, so the claim skips `RTDB`.
The server serves a failed read from the copy or the last read.
The server still needs `RTDB` when it starts, to get the seal.

## The page takes four streams from its server
The desktop page takes `live`, `presence/workers`, `sessions/{sid}` and `requests` from its own server.
It asks `/api/mirror/<path>.json`, which speaks the same event stream from the copy above.
Those four streams need no link to `RTDB`, and work while `RTDB` is down.
A server with no such route says 404; then the page asks `RTDB`.
