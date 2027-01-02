/// What a failed request answers (`DOCS-contract.md` §4).
///
/// The app draws a failure from its `kind`; the text is for logs and for old
/// builds of the app. `retry` says that the same request may succeed under a
/// new id: the done map answers a repeated id with the recorded result.
library;

import 'dart:async';

import 'package:claude_agent/claude_agent.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/diagram.dart';
import 'package:tutor_server/src/event_parts.dart';
import 'package:tutor_server/src/outage.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/session.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/turn.dart';

RequestError _outage(ClaudeUnavailable found) =>
    RequestError(.claudeUnavailable, '$found', extra: found.fields);

/// What [error], of any type, is for the one who asked.
///
/// An unknown one is a bug: the answer names only its type, as its text may
/// hold anything. The caller logs the rest.
RequestError failureOf(Object error) => switch (error) {
  RequestError(:final outage?) => _outage(outage),
  RequestError() => error,
  ClaudeUnavailable() => _outage(error),
  SessionError() || ClaudeError() || TimeoutException() => RequestError(
    .modelError,
    'the tutor model failed: $error',
    mayRetry: true,
  ),
  FormatException(:final message) => RequestError(.badRequest, message),
  ArgumentError() ||
  CardError() ||
  TurnError() ||
  DiagramError() ||
  MalformedEvent() => RequestError(.badRequest, '$error'),
  _ => RequestError(.workerError, 'worker error: ${error.runtimeType}'),
};

/// The `result` node of a failed request, without the time.
Json failureNode(RequestError error) {
  final extra = {
    ...error.extra,
    if (error.extra.containsKey('reason'))
      'reason': FailReason.parse(error.extra['reason']).wire,
  };
  final plain = RequestError(error.code, error.message, extra: extra);
  return {
    ...extra,
    'ok': false,
    'code': error.code.word,
    'error': error.message,
    'error_kind': errorKindOf(plain).wire,
    'retry': error.mayRetry,
    'kind':
        kindOfCode(
          error.code.word,
          reason: error.extra['reason'],
          next: error.extra['next'],
        ) ??
        'err_worker',
  };
}
