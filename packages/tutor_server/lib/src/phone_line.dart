/// Checks the lines of a phone's session one after the other, before they go
/// into a transcript of this PC.
library;

import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/phone_mark.dart';
import 'package:tutor_server/src/session_replay.dart';
import 'package:tutor_server/src/store.dart';

/// The most characters that the JSON of a line may have.
const _longest = 200000;

/// A line is written a moment after its `t`: this much over the clock that
/// never jumps is no jump.
const _slack = 5.0;

/// The events between whose times the clock counts.
const Set<String> timedEvents = {'start', 'learner', 'tutor', 'follow_up_open'};

const Set<String> _notes = {
  'resume', 'next_card', 'stop', 'card_done_manual', handover, 'error', //
  'image_check', 'picture_guard', 'preset', 'prompt', 'rate',
  'card_done_rewrite',
};

const Set<String> _onlyPc = {'credit', phoneBusy};

/// When [line] happened, in seconds; null when it does not say.
double? lineTime(Object? line) {
  if (line is! Json) return null;
  final at = switch (line) {
    {'t': final num at} => at.toDouble(),
    {'t': _} => null,
    {'logged_at': final String stamp} => switch (DateTime.tryParse(stamp)) {
      final DateTime at => secondsOf(at),
      null => null,
    },
    _ => null,
  };
  return at != null && at.isFinite && at > 0 ? at : null;
}

/// The start of the phone that [event] is from, and its seconds on the clock
/// that never jumps; null when it lacks one.
(String boot, double at)? _steady(Json event) => switch (event) {
  {'boot': final String boot, 'mono': final num at}
      when boot.isNotEmpty && at.isFinite =>
    (boot, at.toDouble()),
  _ => null,
};

/// Knows what the lines so far mean for the next one.
class PhoneLines {
  /// Of the phone [device]. With [foreign] no line may go in: it says why.
  new(this.device, {this.foreign});

  /// Which phone.
  final String device;

  /// Why none of its lines may go in.
  final String? foreign;

  bool _isStarted = false;
  bool _isHandedOver = false;
  double _at = 0;
  double? _pending;
  (String boot, double at)? _mono;

  /// Follows [event], which is or now goes in the transcript.
  void follow(Json event) {
    final kind = event['type'];
    if (kind == 'start') _isStarted = true;
    if (kind == handover) _isHandedOver = true;
    if (timedEvents.contains(kind)) {
      _mono = _steady(event);
      _at = max(_at, eventTime(event));
    }
    if (kind == 'learner') {
      _pending = eventTime(event);
    } else if (const {
      'tutor', 'next_card', 'stop', 'follow_up_open', //
    }.contains(kind)) {
      _pending = null;
    }
  }

  /// Why [line] may not go in; null when it may.
  String? refusal(Object? line) {
    if (foreign != null) return foreign;
    if (_isHandedOver) return 'after the handover';
    if (line is! Json) return 'not an object';
    final kind = line['type'];
    if (_onlyPc.contains(kind)) return 'only the PC writes this';
    if (!timedEvents.contains(kind) && !_notes.contains(kind)) {
      return 'unknown type';
    }
    if ((kind == 'start') == _isStarted) {
      return _isStarted ? 'a second start' : 'before the start';
    }
    if (pythonJsonEncode(line).length > _longest) return 'too long';
    return lineTime(line) == null ? 'no time' : null;
  }

  /// The end of the gap before an event at [at] that the steady clock does not
  /// show: the whole gap when a line has none or the phone started again.
  List<double>? _void(Json event, double at) {
    if (_at == 0) return null;
    final passed = switch ((_steady(event), _mono)) {
      ((final boot, final now), (final was, final before)) when boot == was =>
        max(now - before, 0),
      _ => 0.0,
    };
    return at - _at <= passed + _slack ? null : [_at + passed, at];
  }

  /// [line] with the number [number] as it goes in: marked, and without what
  /// only the PC may decide.
  Json cleaned(Json line, int number) {
    final kind = line['type'];
    final at = max(_at, lineTime(line) ?? 0);
    return {
      for (final MapEntry(:key, :value) in line.entries)
        if (key != 'void') key: value,
      't': at,
      if (timedEvents.contains(kind)) 'void': ?_void(line, at),
      if (kind == 'start') 'carry_in': 0.0, // the PC pays parts of minutes
      if (kind == 'resume') 'pending_at': _pending,
      'phone': device,
      'phone_n': number,
    };
  }
}
