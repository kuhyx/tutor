/// The client half of the relay protocol (DOCS-contract §4).
///
/// The client PUTs only `requests/{rid}/req` (so a retry never clobbers
/// the worker's `claim`/`result`), then follows `requests/{rid}` until a
/// result lands, over the one `requests` listen every request shares
/// (`request_hub.dart`). A retry re-PUTs the very same `req`: same rid,
/// same `sent_at` (the first Send press), never a new rid.
///
/// The desktop page, served by the PC's own server on the loopback, hands
/// `req` to that server instead (`POST /api/relay/{rid}`): the server
/// writes it to RTDB and starts on it at once. A browser holds only 6
/// HTTP/1.1 sockets to RTDB, and its streams can take them all, so a PUT
/// from the page could wait a minute for one. If the local POST fails, the
/// page PUTs to RTDB as before.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:tutor/drill/drill_models.dart';
import 'package:tutor/model/ids.dart';
import 'package:tutor/model/json.dart';
import 'package:tutor/model/request.dart';
import 'package:tutor/model/request_body.dart';
import 'package:tutor/relay/blocked.dart';
import 'package:tutor/relay/error_text.dart';
import 'package:tutor/relay/relay_kinds.dart';
import 'package:tutor/relay/request_hub.dart';
import 'package:tutor/sync/rtdb_client.dart';
import 'package:tutor/sync/rtdb_stream.dart';
import 'package:tutor/util/load_steps.dart';
import 'package:tutor/util/ulid.dart';

/// A request with its identity fixed, ready to (re)send.
class PendingRequest {
  /// Creates the pair.
  const new(this.rid, this.req);

  /// Request id (ULID).
  final String rid;

  /// The `req` node, written unchanged on every attempt.
  final RequestReq req;
}

/// Where a request stands, as the UI shows it.
sealed class RelayStatus {
  const new();

  /// A blocking result: its call to action is the next step.
  bool get blocks =>
      this is RelayFailed && (this as RelayFailed).blocked != null;
}

/// The `req` PUT failed; nothing may have arrived. Offer Retry.
class RelayNotSent extends RelayStatus {
  /// Creates the status.
  const new(this.error);

  /// The transport error.
  final Object error;

  /// Text for kuhy.
  String get text => offlineText;
}

/// Written, not claimed yet (the PC may be offline: it waits).
class RelayQueued extends RelayStatus {
  /// Creates the status.
  const new();
}

/// Claimed; the worker is in [phase].
class RelayWorking extends RelayStatus {
  /// Creates the status.
  const new(this.phase, this.attempt);

  /// Worker phase.
  final Phase phase;

  /// Attempt number.
  final int attempt;
}

/// Finished successfully.
class RelayDone extends RelayStatus {
  /// Creates the status.
  const new(this.data);

  /// Kind-specific result data.
  final Json data;
}

/// Finished with an error the worker reported.
class RelayFailed extends RelayStatus {
  /// Creates the status.
  const new({
    required this.code,
    required this.text,
    this.kind,
    this.retry = false,
    this.unavailable,
    this.blocked,
  });

  /// Error code.
  final String? code;

  /// For a blocking code (locked, no_card_left): why, and
  /// what fixes it (a call to action, not an error).
  final Blocked? blocked;

  /// The case, drawn as a glyph (DOCS-relay-kinds.md); null = unknown code.
  final String? kind;

  /// The app's own sentence for the case: spoken only, never the worker's.
  final String text;

  /// The worker suggests retrying.
  final bool retry;

  /// When Claude is back, for `claude_unavailable` (the drill fallback).
  final Unavailable? unavailable;
}

/// Maps a `requests/{rid}` snapshot to a status.
RelayStatus statusOf(Object? node) {
  final j = node is Json ? node : const <String, dynamic>{};
  final result = objOr(j, 'result');
  if (result != null) {
    final r = RequestResult.fromJson(result);
    if (r.ok) return RelayDone(r.data);
    // The worker's `error` is never shown or spoken (logs, old builds):
    // the kind picks the glyph, the app's own sentence is the label.
    final blocked = blockedCodes.contains(r.code)
        ? Blocked.fromResult(result)
        : null;
    final kind = kindOfResult(result);
    return RelayFailed(
      code: r.code,
      kind: kind,
      text:
          blocked?.text() ??
          phoneRefusalText(r.code, result['reason']) ??
          kindText(kind, r.code),
      blocked: blocked,
      retry: r.retry,
      unavailable: r.code == claudeUnavailable
          ? Unavailable.fromError(result)
          : null,
    );
  }
  final claim = objOr(j, 'claim');
  if (claim != null) {
    final c = RequestClaim.fromJson(claim);
    return RelayWorking(c.phase, c.attempt);
  }
  return const RelayQueued();
}

/// Sends requests and follows them to their result.
class RequestRelay {
  /// Creates the relay for device [dev].
  new({
    required this.client,
    required this.stream,
    required this.dev,
    required this.ulid,
    Uri? local,
    http.Client? localClient,
    int Function()? now,
  }) : _local = local != null && localClient != null && isLoopback(local)
           ? (local, localClient)
           : null,
       _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  /// How long the local server may take to take a request over.
  static const localTimeout = Duration(seconds: 5);

  /// Whether [base] is the PC's own server (the desktop page's origin).
  static bool isLoopback(Uri base) =>
      base.scheme == 'http' &&
      const {'127.0.0.1', 'localhost', '[::1]', '::1'}.contains(base.host);

  /// The desktop page's own server and the client to reach it, or null.
  final (Uri, http.Client)? _local;

  /// REST client.
  final RtdbClient client;

  /// SSE transport.
  final RtdbStream stream;

  late final RequestHub _hub = RequestHub(stream);

  /// Requests being followed (the shared `rev` listen waits while any are,
  /// so they never cost an extra connection).
  ValueListenable<int> get inFlight => _hub.inFlight;

  /// This install's device id.
  final String dev;

  /// rid source.
  final UlidGenerator ulid;
  final int Function() _now;

  /// Fixes rid and `sent_at` for [body]: call once per Send press.
  PendingRequest prepare(RequestBody body) => PendingRequest(
    ulid.next(),
    RequestReq(kind: body.kind, dev: dev, sentAt: _now(), body: body.body),
  );

  /// The same request under a NEW rid, same `sent_at`: how a result with
  /// `retry:true` is re-sent (the old rid is done on the worker).
  PendingRequest renew(PendingRequest pending) =>
      PendingRequest(ulid.next(), pending.req);

  /// Sends [body] and follows it.
  Stream<RelayStatus> send(RequestBody body) => resend(prepare(body));

  /// (Re)PUTs [pending]'s `req` and follows it to its result. Never mints a
  /// new rid: retries are idempotent on the worker's done-map. Each step is
  /// told to the wait it is listened to in ([LoadTrack.current]).
  Stream<RelayStatus> resend(PendingRequest pending) async* {
    final track = LoadTrack.current;
    try {
      // No await at all off the desktop: the PUT starts in this same turn.
      if (_local == null || !await _sendLocally(pending)) {
        await client.put(Paths.requestReq(pending.rid), pending.req.toJson());
      }
    } on Object catch (error) {
      // `on Object`: token failures and network errors alike mean "not
      // sent"; the UI offers Retry with this same pending request.
      yield RelayNotSent(error);
      return;
    }
    track?.at(LoadStep.queue);
    yield* watch(pending.rid).map((status) {
      if (status case RelayWorking(:final phase)) {
        // Taken by the PC, also in a phase this build does not know.
        track?.reach(Steps.ofPhase(phase) ?? LoadStep.claim);
      }
      return status;
    });
  }

  /// Hands [pending] to the PC's own server; false = PUT it to RTDB instead.
  Future<bool> _sendLocally(PendingRequest pending) async {
    final local = _local;
    if (local == null) return false;
    final (base, web) = local;
    try {
      final response = await web
          .post(
            base.resolve('/api/relay/${pending.rid}'),
            headers: const {'content-type': 'application/json'},
            body: jsonEncode(pending.req.toJson()),
          )
          .timeout(localTimeout);
      return response.statusCode == 202;
    } on Object {
      // `on Object`: an old server (404), a refused socket or a timeout
      // all mean the same thing: send it the old way. A late success is
      // harmless, the PUT writes the very same `req`.
      return false;
    }
  }

  /// Follows `requests/{rid}` until a result; emits each distinct status.
  /// Not `async*`: its cancel would wait for the next change of the node,
  /// which never comes once the request is gone.
  Stream<RelayStatus> watch(String rid) {
    String? last;
    return _hub
        .watch(rid)
        .transform(
          StreamTransformer.fromHandlers(
            handleData: (node, out) {
              RelayStatus status;
              try {
                status = statusOf(node);
              } on FormatException {
                // RTDB content is untrusted: a malformed claim/result ends
                // the follow loudly instead of spinning on "queued" forever.
                status = const RelayFailed(code: null, text: unreadableText);
              }
              final key = _describe(status);
              if (key != last) {
                last = key;
                out.add(status);
              }
              if (status is RelayDone || status is RelayFailed) out.close();
            },
          ),
        );
  }

  static String _describe(RelayStatus s) => switch (s) {
    RelayWorking(:final phase, :final attempt) => 'working $phase $attempt',
    _ => s.runtimeType.toString(),
  };
}
