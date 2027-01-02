/// What the page on this PC gets from this server instead of the database: its
/// live listens, and a fast Send.
///
/// A browser holds only 6 connections to the database, so a Send waited up to
/// 90 s for a free one (2026-12-13). Here the page hands its request to this
/// server, which writes it to the database, so the phone and the claim work as
/// before, and serves it at once. The page follows the request as always.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart' hide RequestServer;
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/relay/inbox.dart';
import 'package:tutor_server/src/relay/local_first.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/relay/request_server.dart';
import 'package:tutor_server/src/relay/session_nodes.dart';
import 'package:tutor_server/src/relay/tree.dart';
import 'package:tutor_server/src/relay/worker_beat.dart';
import 'package:tutor_server/src/store.dart';

const _listenPath = '/api/mirror/';
const _sendPath = '/api/relay/';
const _nodes = {'live', 'presence/workers', 'requests'};

/// The node of the URL path [raw], after `/api/mirror/`; null for one that is
/// not served here.
String? mirroredNode(String raw) {
  final path = raw.replaceFirst(RegExp(r'\.json$'), '');
  final root = '${tutorLayout.root}/';
  if (!path.startsWith(root)) return null;
  final node = path.substring(root.length);
  if (_nodes.contains(node)) return node;
  return switch (node.split('/')) {
    ['sessions', final id] when isSessionId(id) => node,
    _ => null,
  };
}

/// Serves both.
class LocalPage {
  /// The requests go to [_inbox] and [_server]; [_tree] has the copy. A quiet
  /// listen says each [keepAlive] that it lives.
  new(
    this._parts,
    this._tree, {
    required this._inbox,
    required this._server,
    required this._beat,
    this.keepAlive = const Duration(seconds: 30),
  });

  final RelayParts _parts;
  final LocalFirst _tree;
  final Inbox _inbox;
  final RequestServer _server;
  final WorkerBeat _beat;

  /// The longest silence of a listen.
  final Duration keepAlive;

  /// Answers [request] if it is one of these; whether it is.
  Future<bool> take(HttpRequest request) async {
    final path = request.uri.path;
    if (request.method == 'GET' && path.startsWith(_listenPath)) {
      await _listen(request, path.substring(_listenPath.length));
      return true;
    }
    if (request.method == 'POST' && path.startsWith(_sendPath)) {
      await _send(request, path.substring(_sendPath.length));
      return true;
    }
    return false;
  }

  /// Fills [node] from the files if this worker has not written it yet.
  Future<void> _seed(String node) async {
    final mirror = _tree.mirror;
    if (mirror.knows(node)) return;
    switch (node) {
      case 'live':
        mirror.fill(node, _parts.publisher.liveNode());
      case 'presence/workers':
        mirror.fill('$node/${_parts.worker}', {
          ..._beat.node(),
          'beat': msOf(_parts.now()),
        });
      case 'requests':
        break; // the stream of the database brings them
      case _:
        final id = node.split('/').last;
        final found = await _parts.publisher.nodesOf(id);
        if (found == null) return;
        mirror.fill(node, {
          'meta': found.meta,
          'msgs': found.messages,
          'receipts': found.receipts,
        });
    }
  }

  String? _startAt(Uri uri) {
    final raw = uri.queryParameters['startAt'];
    if (raw == null) return null;
    try {
      final key = jsonDecode(raw);
      return key is String ? key : null;
    } on FormatException catch (error) {
      _parts.log('WARNING', 'a listen whose startAt is no JSON: $error');
      return null;
    }
  }

  Future<void> _listen(HttpRequest request, String raw) async {
    final out = request.response;
    final node = mirroredNode(raw);
    if (node == null) {
      out
        ..statusCode = HttpStatus.notFound
        ..write('not mirrored');
      await out.close();
      return;
    }
    await _seed(node);
    out
      ..bufferOutput = false
      ..headers.set('content-type', 'text/event-stream; charset=utf-8')
      ..headers.set('cache-control', 'no-store');
    void frame(String kind, Object? data) =>
        out.write('event: $kind\ndata: ${jsonEncode(data)}\n\n');
    final heard = _tree.mirror
        .listen(
          node,
          startAt: node == 'requests' ? _startAt(request.uri) : null,
        )
        .listen((event) {
          if (event case RtdbPut(:final path, :final data)) {
            frame('put', {'path': path, 'data': data});
          } else if (event case RtdbPatch(:final path, :final data)) {
            frame('patch', {'path': path, 'data': data});
          }
        });
    final alive = Timer.periodic(keepAlive, (_) => frame('keep-alive', null));
    try {
      await out.done;
    } on IOException catch (error) {
      _parts.log('INFO', 'the page left its listen: ${describeError(error)}');
    } finally {
      alive.cancel();
      await heard.cancel();
    }
  }

  Future<void> _send(HttpRequest request, String id) async {
    Object? body;
    try {
      body = jsonDecode(await utf8.decodeStream(request));
    } on FormatException catch (error) {
      _parts.log('WARNING', 'the body of a local send is no JSON: $error');
    }
    final (status, answer) = await accept(id, body);
    final out = request.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(answer));
    await out.close();
  }

  /// Writes the request [id], whose node is [body], and serves it; the status
  /// and the answer.
  Future<(int, Json)> accept(String id, Object? body) async {
    if (!isValidRid(id) || body is! Json) {
      return (
        HttpStatus.badRequest,
        {'error': 'a ULID rid and a req object are needed'},
      );
    }
    try {
      await _parts.tree.put('requests/$id/req', body);
    } on RtdbError catch (error) {
      final why = describeError(error);
      _parts.log('WARNING', 'the local send of $id is not written: $why');
      return (HttpStatus.badGateway, {'error': why});
    }
    // The echo of the stream may be here already.
    if (!_inbox.nodeOf(id).containsKey('req')) {
      final created = body['created'];
      _inbox.place(id, {
        ...body,
        'created': created is int ? created : msOf(_parts.now()),
      });
    }
    if (_parts.done[id] == null) _server.local.add(id);
    _inbox.scan();
    return (HttpStatus.accepted, {'rid': id});
  }
}
