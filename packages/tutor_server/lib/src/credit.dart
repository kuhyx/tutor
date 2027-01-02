/// Writes the signed minutes: one row in the ledger for each span of them.
///
/// `entry_id` is `<session>-m<n>`, where `n` is the last minute in the row, so
/// a second try writes the same id. `detail.ended_at` picks the day; the
/// caller splits a span at midnight. Each row is read back: only one that is
/// there and verifies is recorded.
library;

import 'dart:io';

import 'package:earned_time/earned_time.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/clock_events.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/ledger_pay.dart';
import 'package:tutor_server/src/store.dart';

/// The day has its most minutes.
const dailyCapError = 'daily cap';

/// The day's target before earned_time had one for each weekday.
const dailyTargetMinutes = 60;

/// Whether the row is in the ledger and verifies, and else the [error].
/// [minutes] is what it paid, [minutesToday] what pays the bonus today.
typedef CreditReceipt = ({
  bool isRecorded,
  int minutes,
  int minutesToday,
  String entryId,
  String? error,
});

/// Which module the minutes belong to. A review has the activity `review`.
typedef Taught = ({String? subject, String? module, String? activity});

/// Minutes of nothing that a module teaches.
const Taught untracked = (subject: null, module: null, activity: null);

/// The local day of [seconds]: its date, its midnight and the next one.
({String day, double from, double until}) localDay(double seconds) {
  final day = dayOfSeconds(seconds)!;
  double midnight(int ahead) =>
      secondsOf(DateTime(day.year, day.month, day.day + ahead));
  return (day: '$day', from: midnight(0), until: midnight(1));
}

/// The id of the row that ends with the minute [last].
String entryIdFor(String session, int last) => '$session-m$last';

/// The signed row for [minutes] that end with [last].
Json creditRow(
  BlockReady last,
  int minutes,
  String session,
  List<int> key, {
  required double now,
  Taught taught = untracked,
}) {
  final row = <String, Object?>{
    'kind': kindFor(taught.subject),
    'entry_id': entryIdFor(session, last.block),
    'day': localDay(last.endedAt).day,
    'created_at': now,
    'detail': {
      'session_id': session,
      'block': last.block,
      'minutes': minutes,
      'active_seconds': last.activeSeconds,
      'ended_at': last.endedAt,
      'checks_passed': last.checksPassed,
      'checks_total': last.checksTotal,
      'subject': ?taught.subject,
      'module': ?taught.module,
      'activity': ?taught.activity,
    },
  };
  return row..['hmac'] = rowSignature(row, key);
}

/// The ledger of the tutor.
class CreditLedger {
  /// At [paths]; [warn] gets each failure.
  new(this.paths, {required this.warn});

  late final _earned = EarnedTime(focus: null, log: warn);

  /// The files.
  final LedgerPaths paths;

  /// Gets what goes to the log of the service.
  final void Function(String) warn;

  /// The minutes that the full reward takes on the day of [seconds].
  int targetMinutes(double seconds) =>
      _earned.tutorQuotaOn(
        paths.ledger,
        paths.keyFile,
        dayOfSeconds(seconds)!,
      ) ??
      dailyTargetMinutes;

  /// The minutes of [session] that the ledger pays. Only it knows: a receipt
  /// can say "failed" for a row that was written.
  Set<int> sessionMinutes(String session) {
    final key = readKey(paths.keyFile, warn: warn);
    if (key == null) return {};
    final List<Object?> rows;
    try {
      rows = readRows(paths.ledger);
    } on LedgerError catch (error) {
      warn('ledger unreadable, no minutes known paid: $error');
      return {};
    }
    final own = RegExp('^${RegExp.escape(session)}-([bm])([0-9]+)\$');
    final paid = <int>{};
    for (final row in rows) {
      if (row is! Json || !minuteKinds.contains(row['kind'])) continue;
      final found = own.firstMatch(pythonStrOf(row['entry_id']));
      if (found == null || !rowIsGenuine(row, key)) continue;
      final number = int.parse(found[2]!);
      final (last, count) = found[1] == 'b'
          ? (legacyMinutes * number, legacyMinutes)
          : (number, minutesOf(row));
      paid.addAll([for (var at = last - count + 1; at <= last; at++) at]);
    }
    return paid;
  }

  /// The rows of [kinds] that pay, for a display: none when the ledger or its
  /// key cannot be read.
  Paid paid([Set<String> kinds = const {creditKind}]) {
    final key = readKey(paths.keyFile, warn: warn);
    if (key == null) return const {};
    try {
      return payingRows(readRows(paths.ledger), key, kinds);
    } on LedgerError catch (error) {
      warn('ledger unreadable, its minutes show as none: $error');
      return const {};
    }
  }

  /// Writes the row for [minutes] that end with [last], and reads it back.
  Future<CreditReceipt> credit(
    BlockReady last,
    int minutes,
    String session, {
    required double now,
    Taught taught = untracked,
  }) async {
    if (session.isEmpty || minutes < 1 || minutes > last.block) {
      throw ArgumentError(
        'bad credit request: session ${pythonReprOf(session)}, '
        '$minutes min to ${last.block}',
      );
    }
    final id = entryIdFor(session, last.block);
    final key = readKey(paths.keyFile, warn: warn);
    if (key == null) {
      return _refused(id, 'signing key unreadable: ${paths.keyFile.path}');
    }
    final row = creditRow(
      last,
      minutes,
      session,
      key,
      now: now,
      taught: taught,
    );
    try {
      return await withLedger(paths.lock, () async {
        final outcome = appendRow(row, key);
        return _readBack(readRows(paths.ledger), key, id, outcome, now);
      });
    } on LedgerError catch (error) {
      warn('credit $id not recorded: $error');
      return _refused(id, '$error');
    } on IOException catch (error) {
      warn('credit $id not recorded: $error');
      return _refused(id, '$error');
    }
  }

  /// Adds [row], cut to what the day has left. Gives why not, if so, and the
  /// minutes that it pays. The caller holds the lock.
  ({String? refusal, int paid}) appendRow(Json row, List<int> key) {
    final rows = readRows(paths.ledger);
    final detail = row['detail']! as Json;
    final same = rows.whereType<Json>().where(
      (other) => other['entry_id'] == row['entry_id'],
    );
    if (same.isNotEmpty) {
      final isThere = same.any(
        (other) => rowIsGenuine(other, key) && other['day'] == row['day'],
      );
      return (
        refusal: isThere
            ? null
            : 'entry_id already present (unverified or another day)',
        paid: 0,
      );
    }
    final day = localDay(detail['ended_at']! as double);
    final paid = payingRows(rows, key, {row['kind']! as String});
    final room = dailyCapMinutes - minutesBetween(paid, day.from, day.until);
    if (room <= 0) return (refusal: dailyCapError, paid: 0);
    if (detail['minutes']! as int > room) {
      detail['minutes'] = room;
      row
        ..remove('hmac')
        ..['hmac'] = rowSignature(row, key);
    }
    writeRows(paths.ledger, [...rows, row]);
    return (refusal: null, paid: detail['minutes']! as int);
  }
}

CreditReceipt _refused(String id, String error) =>
    (isRecorded: false, minutes: 0, minutesToday: 0, entryId: id, error: error);

CreditReceipt _readBack(
  List<Object?> stored,
  List<int> key,
  String id,
  ({String? refusal, int paid}) outcome,
  double now,
) {
  final row = payingRows(stored, key, minuteKinds)[id];
  final error =
      outcome.refusal ??
      (row == null ? 'row not found verified on read-back' : null);
  final day = localDay(now);
  return (
    isRecorded: error == null,
    // The same row was there already: what it paid.
    minutes: error == null && outcome.paid == 0 ? row!.$2 : outcome.paid,
    minutesToday: minutesBetween(payingRows(stored, key), day.from, day.until),
    entryId: id,
    error: error,
  );
}
