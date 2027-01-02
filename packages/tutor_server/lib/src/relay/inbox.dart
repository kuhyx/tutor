/// Watches `requests`: which one goes to which lane, and which is old.
///
/// The stream mirrors the whole node, with the claims and results of this
/// worker. Only a request without a result and without a live lease is served.
/// A lease of this worker itself is of a process that died, so it is taken over
/// at once. What the stream cannot say, as a lease that ran out, the scan of
/// each minute finds.
library;

import 'dart:async';

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart' hide RequestServer;
import 'package:tutor_server/src/one_by_one.dart';
import 'package:tutor_server/src/relay/field_checks.dart';
import 'package:tutor_server/src/relay/request.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/relay/request_server.dart';
import 'package:tutor_server/src/relay/session_nodes.dart';
import 'package:tutor_server/src/store.dart';

/// The time between two scans.
const scanEvery = Duration(minutes: 1);

const int _keep = 24 * 3600 * 1000;

Lane _laneOf(Json node) =>
    requestKinds[fieldsOf(node['req'])['kind']]?.$1 ?? .chat;

/// The mirrored requests, and one queue for each lane.
class Inbox {
  /// Gives the requests to [_server].
  new(this._parts, this._server);

  final RelayParts _parts;
  final RequestServer _server;
  final Map<Lane, OneByOne> _lanes = {
    for (final lane in Lane.values) lane: OneByOne(),
  };
  final Set<String> _queued = {};
  final Set<String> _serving = {};
  final Set<String> _ignored = {};
  final Set<String> _old = {};
  Json _tree = {};

  /// Set when the worker leaves: nothing new is served.
  bool isDraining = false;

  /// Whether no request is served now: each has its answer in the database.
  bool get isIdle => _serving.isEmpty;

  /// What is mirrored of the request [id]; empty for nothing.
  Json nodeOf(String id) => fieldsOf(_tree[id]);

  /// Mirrors one event of the stream, and looks what there is to do.
  void take(RtdbEvent event) {
    _tree = fieldsOf(applyEvent(_tree, event));
    scan();
  }

  /// Mirrors that the request [id] is [request], before the stream says so.
  void place(String id, Json request) =>
      _tree = fieldsOf(setAt(_tree, '$id/req', request));

  bool _isWanted(Json node) =>
      node['req'] != null &&
      node['result'] == null &&
      isClaimable(
        node['claim'],
        DateTime.fromMillisecondsSinceEpoch(msOf(_parts.now())),
        own: _parts.worker,
      );

  bool _isOld(Json node) => switch (fieldsOf(node['result'])['at']) {
    final int at => at < msOf(_parts.now()) - _keep,
    _ => false,
  };

  /// Queues what can be served, by id, and notes what is old.
  void scan() {
    for (final id in _tree.keys.toList()..sort()) {
      final node = _tree[id];
      if (_queued.contains(id) || _ignored.contains(id) || node is! Json) {
        continue;
      }
      if (!isValidRid(id)) {
        _ignored.add(id);
        _parts.log('WARNING', 'a request whose id is no ULID is ignored');
      } else if (_isOld(node)) {
        _ignored.add(id);
        _old.add(id);
      } else if (!isDraining && _isWanted(node)) {
        _queued.add(id);
        final lane = _laneOf(node);
        unawaited(_lanes[lane]!.run(() => _serve(id, lane)));
      }
    }
  }

  Future<void> _serve(String id, Lane lane) async {
    try {
      final node = _tree[id];
      if (isDraining || node is! Json) return;
      _serving.add(id);
      final result = await _server.serve(id, node['req'], lane);
      // Its echo may come late, and the request must not be served again.
      if (result != null && _tree[id] is Json) {
        _tree = fieldsOf(
          setAt(_tree, '$id/result', {...result, 'at': msOf(_parts.now())}),
        );
      }
    } on Object catch (error) {
      _parts.log(
        'WARNING',
        'request $id is not served, a later scan tries it again: '
            '${describeError(error)}',
      );
    } finally {
      _serving.remove(id);
      _queued.remove(id);
    }
  }

  /// Deletes the requests that were answered over a day ago; the done map still
  /// knows them.
  Future<void> collect() async {
    for (final id in _old.toList()) {
      _old.remove(id);
      try {
        await _parts.tree.delete('requests/$id');
      } on RtdbError catch (error) {
        _ignored.remove(id);
        _parts.log(
          'WARNING',
          'request $id is not deleted: ${describeError(error)}',
        );
      }
    }
  }
}
