/// The engagement clock: how much of a session was real study.
///
/// Time counts in two gaps. From a message of the tutor to the reply, when the
/// reply comes within [replyTimeout] and is no filler. From such a reply to
/// the next message of the tutor, at most [generationCap]. A gap that is below
/// zero, as the clock of the PC stepped back, counts nothing.
///
/// Each [unitSeconds] give one [BlockReady], at most [maxUnits] in a session.
/// Checks are counted for its report and hold nothing back.
library;

import 'dart:math';

import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/clock_events.dart';
import 'package:tutor_server/src/store.dart';

/// Long enough to think a question through.
const double replyTimeout = 600;

/// A gap that a restart excuses never counts more than this.
const double outageCap = 3600;

/// The most that the answer of the tutor counts.
const double generationCap = 60;

/// A unit is one active minute.
const double unitSeconds = 60;

/// In one session. The ledger has the cap of the day.
const maxUnits = 60;

/// The reply took too long.
const stalled = 'no reply for 10 min';

/// The reply was filler.
const lowEffort = 'low-effort reply';

/// The tutor took too long.
const tutorOverdue = 'tutor not responding';

/// A time in seconds, from and to.
typedef Span = (double from, double to);

/// [spans] sorted, those that touch made one; empty ones are left out.
List<Span> joinSpans(Iterable<Span> spans) {
  final sorted = [
    for (final span in spans)
      if (span.$2 > span.$1) span,
  ]..sort((a, b) => a.$1 == b.$1 ? a.$2.compareTo(b.$2) : a.$1.compareTo(b.$1));
  final out = <Span>[];
  for (final (from, to) in sorted) {
    if (out.lastOrNull case (final start, final end) when from <= end) {
      out.last = (start, max(end, to));
    } else {
      out.add((from, to));
    }
  }
  return out;
}

/// Counts the active seconds of one session.
class EngagementClock {
  /// Starts at zero. [carryIn] seconds of earlier cards count toward the first
  /// unit; the [busy] times were counted by another session.
  new({this.carryIn = 0, Iterable<Span> busy = const []})
    : _busy = joinSpans(busy);

  /// Seconds of earlier cards that count toward the first unit.
  final double carryIn;

  final List<Span> _busy;
  final List<Span> _counted = [];
  final List<BlockReady> _earned = [];
  double _active = 0;
  int _released = 0;
  String? _pausedReason;

  /// The message of the tutor that has no reply yet.
  double? _tutorAt;

  /// The last restart of the server that is excused.
  double? _restartedAt;

  /// The reply that counted and waits for the tutor.
  double? _replyAt;
  bool _isCheckOpen = false;
  int _passed = 0;
  int _checks = 0;

  /// The seconds so far.
  double get activeSeconds => _active;

  /// The times that counted, without the busy ones.
  List<Span> get counted => joinSpans(_counted);

  /// From when to when a reply that still comes may count; null for none. A
  /// restart may excuse one that [isPending]: it waits for the tutor.
  Span? openWindow({required bool isPending}) => switch (_tutorAt) {
    null => null,
    final opened => (
      opened,
      opened + (isPending || _restartedAt != null ? outageCap : replyTimeout),
    ),
  };

  /// The tutor's message was whole at [at].
  void tutorMessage(double at) {
    if (_replyAt case final since?) {
      _accrue(min(at - since, generationCap), since, at);
      _replyAt = null;
    }
    _tutorAt = at;
    _restartedAt = null;
  }

  /// The server came back at [at]. Only a reply of [pendingAt] that waited for
  /// the tutor, and was in time, opens the window again: idle time stays idle.
  void serverRestarted(double at, {required double? pendingAt}) {
    if (pendingAt != null && !_isLate(pendingAt)) excuseRestart(at);
  }

  /// Opens the window again in any case: the rule of old logs, whose restarts
  /// have no `pending_at`. The ledger paid by it.
  void excuseRestart(double at) {
    if (_tutorAt != null) _restartedAt = at;
  }

  /// A stopped session goes on at [at]. The time before counts nothing.
  void reopened(double at) {
    _tutorAt = at;
    _restartedAt = _replyAt = null;
    _isCheckOpen = false;
  }

  /// He replied at [at]; the tutor says whether it [isLowEffort].
  void userReply(double at, String text, {required bool isLowEffort}) {
    final since = _tutorAt;
    if (since == null) return;
    final isLate = _isLate(at);
    _tutorAt = null;
    if (isLowEffort || isFiller(text, checkOpen: _isCheckOpen)) {
      _pausedReason = lowEffort;
      return;
    }
    // A real reply counts the tutor's answer even when it is late.
    _replyAt = at;
    _pausedReason = isLate ? stalled : null;
    if (!isLate) _accrue(at - since, since, at);
  }

  /// The tutor asked a check: a bare yes or no is an answer now.
  void checkPosed() => _isCheckOpen = true;

  /// The check was answered at [at].
  void checkResult(double at, {required bool isPassed}) {
    _isCheckOpen = false;
    _checks++;
    if (isPassed) _passed++;
    _release(at);
  }

  /// The card changed: the check is no longer open.
  void checkDropped() => _isCheckOpen = false;

  /// The units since the last call.
  List<BlockReady> readyBlocks() {
    final fresh = _earned.sublist(_released);
    _released = _earned.length;
    return fresh;
  }

  /// What the app shows. With [now] an open window is judged as it is now;
  /// without, the reason is that of the last gap.
  Json snapshot([double? now]) {
    final reason = switch ((now, _tutorAt, _replyAt)) {
      (final now?, _?, _) => _isLate(now) ? stalled : null,
      (final now?, null, final reply?) =>
        now - reply > generationCap ? tutorOverdue : null,
      _ => _pausedReason,
    };
    return {
      'active_seconds': _active,
      'blocks_earned': _earned.length,
      'paused': reason != null,
      'paused_reason': reason,
    };
  }

  bool _isLate(double at) {
    final opened = _tutorAt ?? 0;
    return at - (_restartedAt ?? opened) > replyTimeout ||
        at - opened > outageCap;
  }

  void _accrue(double seconds, double start, double at) {
    if (seconds > 0) {
      final end = start + seconds;
      var taken = 0.0;
      for (final (from, to) in _busy) {
        taken += max(0, min(end, to) - max(start, from));
      }
      _active += max(0, seconds - taken);
      _countFree(start, end);
    }
    _release(at);
  }

  /// Keeps the parts from [start] to [end] that are not busy.
  void _countFree(double start, double end) {
    var at = start;
    for (final (from, to) in _busy) {
      if (to > at && from < end) {
        _counted.add((at, from));
        at = to;
      }
    }
    _counted.add((at, end));
  }

  void _release(double at) {
    while (_earned.length < maxUnits &&
        _active + carryIn >= (_earned.length + 1) * unitSeconds) {
      _earned.add((
        block: _earned.length + 1,
        activeSeconds: _active,
        endedAt: at,
        checksPassed: _passed,
        checksTotal: _checks,
      ));
    }
  }
}
