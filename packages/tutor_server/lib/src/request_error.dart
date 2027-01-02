/// The one error of a curriculum request: a code of the contract and a text
/// that kuhy reads, so it says what to do.
library;

import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/outage.dart';
import 'package:tutor_server/src/store.dart';

/// Why a request was refused (`DOCS-contract.md` §4).
enum RequestCode {
  /// The request itself is wrong.
  badRequest('bad_request'),

  /// No such session is open.
  notLive('not_live'),

  /// Another session is live.
  sessionLive('session_live'),

  /// The module is not open yet.
  locked('locked'),

  /// There is nothing to teach now.
  noCardLeft('no_card_left'),

  /// No such card.
  unknownCard('unknown_card'),

  /// The plan changed in the meantime.
  planConflict('plan_conflict'),

  /// The change of the card is not allowed.
  editRefused('edit_refused'),

  /// The request for a focus project is not allowed.
  focusRefused('focus_refused'),

  /// The model gave nothing usable.
  modelError('model_error'),

  /// Claude has no quota left, is overloaded or cannot be reached.
  claudeUnavailable('claude_unavailable'),

  /// The free model gave nothing usable; the same request may do better.
  freeUnavailable('free_unavailable'),

  /// The question was answered, replaced or lost with a restart.
  unknownPrompt('unknown_prompt'),

  /// Too many tries.
  gaveUp('gave_up'),

  /// A bug.
  workerError('worker_error');

  new(this.word);

  /// The word in the contract.
  final String word;
}

/// A refused request.
class RequestError implements Exception {
  /// With [code] and a [message] for kuhy.
  const new(
    this.code,
    this.message, {
    this.extra = const {},
    this.errorKind,
    this.outage,
    this.mayRetry = false,
  });

  /// Why.
  final RequestCode code;

  /// What to do.
  final String message;

  /// More fields of the answer, as the next step for `no_card_left`.
  final Json extra;

  /// The cause in finer words than [code]: a pinned page that cannot be read
  /// is `sources_missing`.
  final String? errorKind;

  /// The outage behind [RequestCode.claudeUnavailable], if a call found one.
  final ClaudeUnavailable? outage;

  /// Whether the same request may succeed if it is sent once more.
  final bool mayRetry;

  /// The `result` node of the request, answered at [at].
  Json result(int at) => {
    ...extra,
    'ok': false,
    'at': at,
    'code': code.word,
    'error': message,
    'retry': mayRetry,
    'kind':
        kindOfCode(code.word, reason: extra['reason'], next: extra['next']) ??
        'err_worker',
  };

  @override
  String toString() => message;
}

/// The cause of [error] in the words of the relay, from its type and its code,
/// never from its message. An outage comes first.
ErrorKind errorKindOf(RequestError error) {
  if (error.outage?.reason ?? error.extra['reason'] case final String reason
      when error.outage != null || error.code == .claudeUnavailable) {
    return switch (reason) {
      'rate_limit' => .claudeLimit,
      'overloaded' => .claudeOverloaded,
      'network' => .claudeNetwork,
      'not_logged_in' => .claudeLogin,
      _ => .other,
    };
  }
  final named = error.errorKind;
  if (named != null && ErrorKind.values.any((one) => one.wire == named)) {
    return ErrorKind.parse(named);
  }
  return switch (error.code) {
    .modelError => .modelFailed,
    .badRequest => .badRequest,
    _ => .other,
  };
}
