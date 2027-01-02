/// Which model answers a request: Claude, the local one while Claude is out,
/// or a free one that he asked for.
///
/// It is refused before the handler runs, so a `next` that no model can serve
/// keeps the session. A session that began with `free` stays on the free
/// gateway; the next `session_start` without it goes back to Claude.
library;

import 'dart:async';
import 'dart:io';

import 'package:tutor_server/src/backend_mode.dart';
import 'package:tutor_server/src/claude_setup.dart';
import 'package:tutor_server/src/local_model.dart';
import 'package:tutor_server/src/outage.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/request_error.dart';

const _patience = Duration(seconds: 3);

RequestError _down(String why) => RequestError(
  .freeUnavailable,
  'the free-model gateway is down: $why',
  mayRetry: true,
);

/// Puts the handlers of one engine on the right model.
class ModelGate {
  /// The gateway of the free models is that of [setup].
  new(this.outages, this.local, this.setup);

  /// Knows whether Claude is out.
  final Outages outages;

  /// Answers while Claude is out.
  final LocalModel local;

  /// Has the address and the key of the gateway.
  final ClaudeSetup setup;

  String _free = ''; // the session on a free model

  bool _isFree(RequestContext context) =>
      _free.isNotEmpty && _free == context.parts.liveId;

  /// Throws when the gateway does not list its models.
  Future<void> _ensureUp() async {
    final key = setup.gatewayKey;
    if (key.isEmpty) throw _down('no OmniRoute API key');
    final client = HttpClient()..connectionTimeout = _patience;
    try {
      final request = await client.getUrl(
        Uri.parse('${setup.gateway}/v1/models'),
      );
      request.headers.set('Authorization', 'Bearer $key');
      final reply = await request.close().timeout(_patience);
      if (reply.statusCode != HttpStatus.ok) {
        throw _down('HTTP ${reply.statusCode}');
      }
    } on IOException catch (error) {
      throw _down('${error.runtimeType}');
    } on TimeoutException {
      throw _down('no answer');
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _ensureAny(RequestContext context) async {
    try {
      await outages.ensureAvailable();
    } on ClaudeUnavailable catch (error) {
      if (!await local.isReady()) rethrow;
      context.parts.log(
        'WARNING',
        '$error; the local model answers ${context.request.kind}',
      );
    }
  }

  /// [handler], which asks a model.
  RequestHandler asks(RequestHandler handler) => (context) async {
    final isStart = context.body['free'] == true;
    if (!isStart && context.request.kind == 'session_start') _free = '';
    if (!isStart && !_isFree(context)) {
      await _ensureAny(context);
      return await handler(context);
    }
    if (isStart) await _ensureUp();
    try {
      final result = await onBackend(() => handler(context), isFree: true);
      _free = context.parts.liveId;
      return result;
    } on ClaudeUnavailable catch (error) {
      throw _down(error.reason);
    }
  };

  /// [handler], which asks no model but must know a free session: a card that
  /// it ends is marked unchecked.
  RequestHandler marks(RequestHandler handler) =>
      (context) async => _isFree(context)
      ? await onBackend(() => handler(context), isFree: true)
      : await handler(context);
}
