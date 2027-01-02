/// Tells "Claude is unavailable" from our own failures, by the fields of the
/// messages.
///
/// - A rejected `rate_limit_event`, HTTP 429, or an account that the program
///   does not serve is a rate limit: never tried again.
/// - Any 5xx is an overload, and a lost connection is the network: these get
///   one more try, for the program has already waited by itself.
///
/// A turn with a good result is never an outage. Anything else stays an error
/// of ours, so that no bug hides behind an outage.
library;

import 'package:claude_agent/claude_agent.dart';
import 'package:tutor_server/src/backend_mode.dart';
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/store.dart';

const _rateLimit = 'rate_limit';
const _tooMany = 429;
const _serverErrors = 500;

/// "Claude Code can't use your Claude subscription, usually because a payment
/// is past due": no field says it.
final _accountBlocked = RegExp(
  r'can.?t use your (?:\w+ )?subscription|payment is past due',
  caseSensitive: false,
);

/// Claude cannot answer now.
class ClaudeUnavailable implements Exception {
  /// For [reason], one of [outageReasons].
  const new(this.reason, [this.resetsAt]);

  /// One of [outageReasons].
  final String reason;

  /// When it should answer again, in unix seconds.
  final int? resetsAt;

  /// What a client needs to show it.
  Json get fields => {'reason': reason, 'resets_at': resetsAt};

  @override
  String toString() {
    final until = (resetsAt ?? 0) == 0 ? '' : ' until $resetsAt';
    return 'Claude is unavailable ($reason)$until';
  }
}

String? _reasonOf({
  Object? status,
  Object? error,
  Object? terminal,
  Object? text,
}) {
  final code = status is int ? status : null;
  if (code == _tooMany ||
      error == _rateLimit ||
      error == 'billing_error' ||
      (text is String && _accountBlocked.hasMatch(text))) {
    return _rateLimit;
  }
  if (code != null) return code >= _serverErrors ? 'overloaded' : null;
  return error == 'server_error' || terminal == 'api_error' ? 'network' : null;
}

ClaudeUnavailable? _ofResult(Json? result, {Object? error}) {
  final found = _reasonOf(
    status: result?['api_error_status'],
    error: error,
    terminal: result?['terminal_reason'],
    text: result?['result'],
  );
  return found == null ? null : ClaudeUnavailable(found);
}

/// The outage that the [messages] of one turn report; null if Claude answered
/// or the failure is ours.
ClaudeUnavailable? outageOf(List<ClaudeMessage> messages) {
  ClaudeUnavailable? rejected;
  Object? error;
  ClaudeMessage? result;
  for (final message in messages) {
    switch (message) {
      case {
        'type': 'rate_limit_event',
        'rate_limit_info': {'status': 'rejected'} && final Json info,
      }:
        rejected = ClaudeUnavailable(
          _rateLimit,
          (info['resetsAt'] as num?)?.toInt(),
        );
      case {'type': 'assistant', 'error': final String said} when said != '':
        error = said;
      case {'type': 'result'}:
        result = message;
    }
  }
  if (result != null && result['is_error'] != true) return null;
  return rejected ?? _ofResult(result, error: error);
}

/// Records the outages of one server and decides about a second try.
class Outages {
  /// Written to [log], at the time that [now] tells in unix seconds.
  const new(this.log, {required this.now, required this.warn, this.probe});

  /// Where the windows are.
  final OutageLog log;

  /// The clock.
  final double Function() now;

  /// Gets one text for each outage.
  final void Function(String) warn;

  /// The quick look of the phone before a program is started; it throws when
  /// Claude is out of reach. Null on the PC: no look.
  final Future<void> Function(double now)? probe;

  /// Records [error]; what comes back knows when the window ends.
  ClaudeUnavailable record(ClaudeUnavailable error) {
    // There the gateway of the free model failed, not Claude.
    if (isFreeBackend) return error;
    final window = log.record(
      error.reason,
      now(),
      resetsAt: error.resetsAt?.toDouble(),
    );
    warn('Claude unavailable (${error.reason}) until ${window.end}');
    return ClaudeUnavailable(error.reason, window.end);
  }

  /// A program that ended on an outage, as a recorded one; else [error].
  Object fromExit(Object error) {
    if (error is! ClaudeExit || error.result == null) return error;
    final found = _ofResult(error.result);
    return found == null ? error : record(found);
  }

  /// [turn], and once more after an overload or a lost connection. The outage
  /// that is thrown in the end is recorded.
  Future<T> retrying<T>(Future<T> Function() turn) async {
    final ClaudeUnavailable first;
    try {
      return await turn();
    } on ClaudeUnavailable catch (error) {
      if (error.reason == _rateLimit) throw record(error);
      warn('Claude ${error.reason}; one more try');
      first = error;
    }
    try {
      return await turn();
    } on ClaudeUnavailable catch (error) {
      throw record(error);
    } on ClaudeGone {
      // The outage ended the program, so it is what the caller has to hear of.
      throw record(first);
    }
  }

  /// Throws while a recorded window lasts: no program is started.
  Future<void> ensureAvailable() async {
    final window = log.current(now());
    if (window != null) throw ClaudeUnavailable(window.reason, window.end);
    await ensureReachable();
  }

  /// Throws when [probe] finds Claude out of reach.
  Future<void> ensureReachable() async => await probe?.call(now());
}
