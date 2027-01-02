/// Serves one request from its claim to its result (`DOCS-contract.md` §4).
///
/// The order matters: the lesson is on the disk and then the result in the done
/// map before the sessions and the result are published. So a crash at any
/// point repeats no call to the model.
library;

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart'
    hide RequestError, RequestHandler;
import 'package:tutor_server/src/one_by_one.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/relay/claim.dart';
import 'package:tutor_server/src/relay/failure.dart';
import 'package:tutor_server/src/relay/field_checks.dart';
import 'package:tutor_server/src/relay/live_trace.dart';
import 'package:tutor_server/src/relay/request.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';

/// Serves the requests, at most one in each lane.
class RequestServer {
  /// With a handler for each kind in [handlers]. [sync] brings the curriculum
  /// up to date and never throws.
  new(
    this._parts, {
    required this.handlers,
    required this.sync,
    required this.building,
    this.poke,
    this.beforeResume,
  });

  final RelayParts _parts;

  /// By kind.
  final Map<String, RequestHandler> handlers;

  /// Before and after each request.
  final Future<void> Function() sync;

  /// Cards are made here too: one thing at a time changes the curriculum.
  final OneByOne building;

  /// Runs after each request that was served.
  final void Function()? poke;

  /// Runs before a session is resumed, with its id.
  final Future<void> Function(String session)? beforeResume;

  /// The id of the request that each lane serves now.
  final Map<Lane, String> current = {};

  /// Sessions that may still show `busy`: to take it away failed, or a worker
  /// died there.
  final Set<String> staleBusy = {};

  /// The requests that the page of this PC gave to this server.
  final Set<String> local = {};

  /// Serves the request [id], of which the database has [stored]; gives its
  /// result, or null when it is not for this worker.
  Future<Json?> serve(String id, Object? stored, Lane lane) async {
    if (_parts.done[id]?['result'] case final Json result) {
      await _answer(id, result);
      return result;
    }
    final claim = Claim(
      _parts.tree,
      id,
      _parts.worker,
      _parts.now,
      log: _parts.log,
      isLocal: local.remove(id),
    );
    if (!await claim.take()) return null;
    current[lane] = id;
    final Json result;
    try {
      result = await _run(claim, stored);
    } finally {
      // Also after a bug: while `busy` shows, he cannot send anything.
      current.remove(lane);
      if (await claim.clearBusy()) {
        staleBusy.remove(claim.session);
      } else {
        staleBusy.add(claim.session);
      }
    }
    await _answer(id, result);
    poke?.call();
    return result;
  }

  Future<void> _answer(String id, Json result) =>
      _parts.tree.put('requests/$id/result', {...result, 'at': kServerTime});

  /// Takes `busy` away from [staleBusy] while nothing is served.
  Future<void> sweepBusy() async {
    if (current.isNotEmpty) return;
    for (final id in staleBusy.toList()..sort()) {
      try {
        await _parts.tree.patch('sessions/$id/meta', {'busy': null});
        await _parts.tree.delete('sessions/$id/progress');
      } on RtdbError catch (error) {
        _parts.log('WARNING', 'busy of $id stays: ${describeError(error)}');
        return;
      }
      staleBusy.remove(id);
    }
  }

  /// From now on the request [id] never runs again.
  void _commit(String id, Object? stored, Json result) {
    final given = fieldsOf(stored);
    _parts.done.add(
      id,
      at: _parts.now(),
      device: textOr(given['dev']),
      kind: textOr(given['kind']),
      result: result,
    );
  }

  Request _checked(Claim claim, Object? stored) {
    if (claim.attempt > maxAttempts) {
      throw const RequestError(.gaveUp, 'gave up after $maxAttempts attempts');
    }
    return Request.of(claim.request, stored);
  }

  Future<Json> _run(Claim claim, Object? stored) async {
    final Request request;
    try {
      request = _checked(claim, stored);
    } on RequestError catch (error) {
      _parts.log('WARNING', 'request ${claim.request} refused: $error');
      final result = failureNode(error);
      _commit(claim.request, stored, result);
      return result;
    }
    final body = request.body;
    if (body['session'] case final String session) {
      claim
        ..session = session
        ..text = switch (body['text']) {
          final String text => text,
          _ => null,
        }
        ..progress = TracePublisher(
          _parts.tree,
          session,
          request.rid,
          every: traceInterval(body),
          log: _parts.log,
        );
    }
    claim.keep();
    try {
      final before = _parts.liveId;
      final context = RequestContext(request, _parts, claim);
      final result = await _handle(context);
      claim.phase = .publishing;
      _commit(request.rid, stored, result);
      await _publish(request.rid, {
        before,
        _parts.liveId,
        claim.session,
        ...context.touched,
      });
      await sync(); // a change of the plan or a taught card moved it
      return result;
    } finally {
      await claim.stop();
    }
  }

  /// The lesson is on the disk: what fails here is written by a later publish.
  Future<void> _publish(String id, Set<String> sessions) async {
    try {
      await _parts.publisher.after(sessions);
    } on RtdbError catch (error) {
      _parts.log(
        'WARNING',
        'request $id was not published: ${describeError(error)}',
      );
    }
  }

  Future<Json> _handle(RequestContext context) async {
    final request = context.request;
    if (request.lane == .chat) _parts.serving.claim = context.claim;
    try {
      return {'ok': true, 'data': await _call(context)};
    } on Object catch (error, stack) {
      final failed = failureOf(error);
      final isLoud = failed.code == .workerError || failed.code == .modelError;
      _parts.log(
        'WARNING',
        'request ${request.rid} (${request.kind}) failed: '
            '${failed.code.word}: $failed${isLoud ? '\n$error\n$stack' : ''}',
      );
      return failureNode(failed);
    } finally {
      if (request.lane == .chat) _parts.serving.claim = null;
    }
  }

  Future<Json> _call(RequestContext context) async {
    await sync();
    final request = context.request;
    if (request.kind == 'session_resume') {
      await beforeResume?.call(request.body['session']! as String);
    }
    final handler = handlers[request.kind]!;
    return request.lane == .build
        ? await building.run(() => handler(context))
        : await handler(context);
  }
}
