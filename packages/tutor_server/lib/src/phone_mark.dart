/// What a transcript that the phone taught says about its minutes on the PC.
///
/// The PC writes the lines of the phone into a transcript of its own, each
/// with `phone` and its number `phone_n`, and replays them. So that no minute
/// is paid twice, it adds `phone_busy` events: `spans` are the times that
/// another session counted, and `settled` is the time of the phone after which
/// all is held until a later event frees it. A line may have `void`, a part of
/// the gap before it that the clock of the phone does not show; that is busy
/// too.
///
/// So each replay finds at least the units of the one before, and each minute
/// is paid once.
library;

import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/clock.dart';
import 'package:tutor_server/src/store.dart';

/// Which times another session counted.
const phoneBusy = 'phone_busy';

/// The phone gave the session to the PC.
const handover = 'handover';

/// Written about a session, not in it.
const Set<String> _about = {phoneBusy, 'credit'};

double _seconds(Object? raw) => (raw! as num).toDouble();

Span _span(Object? raw) => switch (raw) {
  [final num from, final num to] => (from.toDouble(), to.toDouble()),
  _ => throw FormatException('no span of time: $raw'),
};

/// The part of the phone in one transcript.
class PhoneMark {
  new _(this.device);

  /// From the [events]; null for a session of this PC alone.
  static PhoneMark? of(Iterable<Json> events) {
    PhoneMark? mark;
    for (final event in events) {
      final kind = event['type'];
      if (event.containsKey('phone_n') || kind == phoneBusy) {
        mark ??= PhoneMark._(pythonStrOf(event['phone'] ?? ''));
      }
      mark?._take(event, kind);
    }
    return mark;
  }

  /// Which phone.
  final String device;

  /// The highest number of a line that is here.
  int lines = 0;

  /// When the last of them happened.
  double lastAt = 0;

  /// Whether the PC has the session now.
  bool isHandedOver = false;
  bool _isOfPc = false;
  bool _isOver = false;
  final List<Span> _counted = [];
  double? _settled;

  /// Whether the phone may still send lines: the PC must not go on with it.
  bool get isTeaching => !(isHandedOver || _isOver || _isOfPc);

  /// Whether the last thing that happened was its end.
  bool get isOver => _isOver;

  /// Whether the PC went on with it: no line of the phone fits any more.
  bool get isOfPc => _isOfPc;

  /// The times that something else counted, or that the phone cannot prove.
  List<Span> get counted => List.unmodifiable(_counted);

  /// From when on its minutes are held; null for none.
  double? get settled => _settled;

  /// Whether some of its minutes are held until a later event frees them.
  bool get isHeld => _settled != null;

  /// The times that a replay must not count now.
  List<Span> get blocked => [
    ..._counted,
    if (_settled case final from?) (from, lastAt),
  ];

  void _take(Json event, Object? kind) {
    if (event.containsKey('phone_n')) {
      lines = max(lines, event['phone_n']! as int);
      lastAt = max(lastAt, _seconds(event['t'] ?? 0));
      if (kind == handover) isHandedOver = true;
      if (event['void'] case final List<Object?> gone when gone.isNotEmpty) {
        _counted.add(_span(gone));
      }
    } else if (kind == phoneBusy) {
      _counted.addAll([
        ...(event['spans'] as List<Object?>? ?? const []).map(_span),
      ]);
      _settled = (event['settled'] as num?)?.toDouble();
    } else if (!_about.contains(kind)) {
      _isOfPc = true;
    }
    final isEnd =
        kind == 'stop' || (kind == 'next_card' && !pythonTruthOf(event['ui']));
    _isOver = isEnd || (_isOver && kind != 'follow_up_open');
  }
}
