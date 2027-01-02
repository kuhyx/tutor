/// The seconds that no card fills to a minute: a day pays all its active
/// minutes, not those of each card.
///
/// Each card has its own clock, which pays whole minutes only. So a new card
/// starts with the part minute of the day so far ([Leftover.seed]), and
/// [Leftover.pay] writes what the cards of a day earned together but not one by
/// one. The newest card of today can still grow, so it waits.
///
/// A session of the phone was never seeded and comes in parts. While it can
/// still grow it counts nowhere; the live card of the PC then gives its seed
/// back, as the closed cards may fill that minute without it.
///
/// Since [splitFrom] the time of LeetCode is no tutor time: such a card is
/// seeded only from others of its kind, and no row pays its part minutes here.
///
/// The row of a past day counts on the day it is written.
library;

import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' show isSessionId;
import 'package:tutor_server/src/card_source.dart';
import 'package:tutor_server/src/clock.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/ledger_pay.dart';
import 'package:tutor_server/src/phone_index.dart';
import 'package:tutor_server/src/phone_mark.dart';
import 'package:tutor_server/src/session_replay.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/theory_phase.dart';

/// The first day whose LeetCode cards stay out of the time of the tutor.
const splitFrom = '20261123';

final _rowId = RegExp(r'^leftover-(\d{4}-\d{2}-\d{2})-m\d+$');

/// One session of a day.
typedef _Lesson = ({
  String id,
  double active,
  int units,
  double carryIn,
  PhoneMark? phone,
});

double _activeOf(Iterable<_Lesson> lessons) =>
    lessons.fold(0, (sum, one) => sum + one.active);

/// The part minutes of the sessions in one data folder.
class Leftover {
  /// Of the transcripts of [store]; [warn] gets what went wrong.
  new(this.store, {required this.warn});

  /// Where the transcripts are.
  final Store store;

  /// Gets what goes to the log of the service.
  final void Function(String) warn;

  /// The sessions of [day] (`YYYYMMDD`), oldest first: those of LeetCode when
  /// [isGated], else the others.
  List<_Lesson> _lessons(String day, {bool isGated = false}) {
    final found = <_Lesson>[];
    for (final file in transcriptsIn(store.sessions, '$day-')) {
      final name = file.uri.pathSegments.last;
      final id = name.substring(0, name.length - '.jsonl'.length);
      if (!isSessionId(id)) continue;
      final isOther =
          day.compareTo(splitFrom) >= 0 &&
          gatedSubjects.contains(transcriptSubject(file));
      if (isOther != isGated) continue;
      final replay = SessionReplay.of(file, warn: warn);
      if (replay == null) continue;
      final clock = replay.conversation.clock;
      found.add((
        id: id,
        active: clock.activeSeconds,
        units: clock.snapshot()['blocks_earned']! as int,
        carryIn: clock.carryIn,
        phone: replay.phone,
      ));
    }
    return found;
  }

  /// Whether a session of the phone can still grow; [isLive]: its day is today.
  bool _mayGrow(_Lesson lesson, {required bool isLive}) {
    final phone = lesson.phone;
    if (phone == null) return false;
    // What is held may turn out to be counted elsewhere.
    if (phone.isHeld) return true;
    if (phone.isOver) return false;
    if (phone.isHandedOver) return isLive;
    final newest = PhoneIndex(store.sessions, warn: warn).newest(phone.device);
    return compareByCodePoint(lesson.id, newest) >= 0;
  }

  /// The seconds of [day] so far that fill no minute, for a new card of
  /// [subject].
  double seed(String day, String? subject) {
    final lessons = _lessons(day, isGated: gatedSubjects.contains(subject));
    final active = _activeOf(
      lessons.where((one) => !_mayGrow(one, isLive: true)),
    );
    return double.parse(pythonFixed(active % unitSeconds, 3));
  }

  /// The minutes that the cards of [day] earned together but not one by one;
  /// [isLive]: the day is today.
  int owed(String day, {required bool isLive}) {
    final lessons = _lessons(day);
    final hasPhone = lessons.any((one) => one.phone != null);
    final own = hasPhone ? lessons.where((one) => one.phone == null) : lessons;
    final newest = isLive ? own.lastOrNull : null;
    final closed = [
      for (final one in lessons)
        if (one.id != newest?.id && !_mayGrow(one, isLive: isLive)) one,
    ];
    final back = hasPhone ? newest?.carryIn ?? 0 : 0;
    final whole = ((_activeOf(closed) - back) / unitSeconds).floor();
    final paid = closed.fold(0, (sum, one) => sum + min(one.units, maxUnits));
    return max(0, whole - paid);
  }

  /// Pays what is owed for each of [days], or for every day with a transcript,
  /// and gives the minutes that it wrote.
  ///
  /// It writes nothing when all is paid. A failure goes to [warn] and gives 0.
  Future<int> pay(
    CreditLedger ledger, {
    required double now,
    Iterable<String>? days,
  }) async {
    final today = localDay(now).day.replaceAll('-', '');
    final named = {
      ...?days,
      if (days == null)
        for (final file in transcriptsIn(store.sessions))
          _dayIn(file.uri.pathSegments.last),
    }.where((day) => day.compareTo(today) <= 0).toList()..sort();
    final owing = {
      for (final day in named) day: owed(day, isLive: day == today),
    };
    final LedgerPaths(:keyFile, :lock) = ledger.paths;
    final key = readKey(keyFile, warn: warn);
    if (key == null || owing.values.every((minutes) => minutes == 0)) return 0;
    try {
      return await withLedger(lock, () async {
        final paid = _paidIn(readRows(ledger.paths.ledger), key);
        var written = 0;
        for (final MapEntry(key: day, value: minutes) in owing.entries) {
          final name = _dashed(day);
          final missing = minutes - (paid[name] ?? 0);
          if (missing <= 0) continue;
          final row = _row(name, minutes, missing, now, key);
          final done = ledger.appendRow(row, key);
          final how = done.refusal ?? 'ok';
          warn('leftover: ${row['entry_id']} paid ${done.paid} min ($how)');
          written += done.paid;
        }
        return written;
      });
    } on LedgerError catch (error) {
      warn('leftover not paid: $error');
    } on IOException catch (error) {
      warn('leftover not paid: $error');
    }
    return 0;
  }
}

// The day in the name of a transcript.
String _dayIn(String name) => name.length < 8 ? name : name.substring(0, 8);

String _dashed(String day) =>
    '${day.substring(0, 4)}-${day.substring(4, 6)}-${day.substring(6)}';

/// What the rows pay already, by day.
Map<String, int> _paidIn(List<Object?> rows, List<int> key) {
  final paid = <String, int>{};
  for (final MapEntry(key: id, value: row) in payingRows(rows, key).entries) {
    final day = _rowId.firstMatch(id)?[1];
    if (day != null) paid[day] = (paid[day] ?? 0) + row.$2;
  }
  return paid;
}

/// The signed row for [minutes] more of [day], which then has [all] of them.
Json _row(String day, int all, int minutes, double now, List<int> key) {
  final row = <String, Object?>{
    'kind': creditKind,
    'entry_id': 'leftover-$day-m$all',
    'day': localDay(now).day,
    'created_at': now,
    'detail': <String, Object?>{
      'session_id': 'leftover-$day',
      'block': all,
      'minutes': minutes,
      'ended_at': now,
    },
  };
  return row..['hmac'] = rowSignature(row, key);
}
