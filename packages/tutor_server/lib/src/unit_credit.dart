/// Turns the active minutes of a session into rows of the ledger.
///
/// Each run of minutes of one day is one row, and the transcript keeps a
/// receipt of it. The page shows the receipts; what is paid, and so what still
/// needs a row, only the ledger says.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/clock_events.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/ledger_pay.dart';
import 'package:tutor_server/src/one_by_one.dart';
import 'package:tutor_server/src/store.dart';

/// Tells the focus project that he worked on [subject] at [at]. It never
/// throws: the minutes are already written.
typedef FocusBeat = Future<void> Function(
  String subject, {
  required double now,
  required double at,
});

/// Pays minutes, one caller after the other.
class UnitCredit {
  /// Into [ledger]; [beat] hears of each lesson that paid.
  new(this.ledger, {this.beat});

  /// Where the rows are.
  final CreditLedger ledger;

  /// Hears of each lesson that paid.
  final FocusBeat? beat;

  /// "What is paid" and the write are one step: two callers may pay the same
  /// session, and rows that overlap have different ids.
  final _queue = OneByOne();

  /// Writes a row for each run of [units] that is not paid yet, and gives the
  /// receipts in order. After the cap of the day it stops.
  ///
  /// [taughtOf] gets the last minute of a run and says what it taught. Work on
  /// [subject] that paid also counts for the focus project.
  Future<List<Json>> pay(
    Iterable<BlockReady> units,
    String session, {
    required double now,
    String? subject,
    Taught? Function(BlockReady last)? taughtOf,
  }) async {
    final (rows, beatAt) = await _queue.run(
      () => _write(units, session, now, taughtOf),
    );
    if (subject != null && subject.isNotEmpty && beatAt != null) {
      await beat?.call(subject, now: now, at: activityTime(now, beatAt));
    }
    return rows;
  }

  /// [pay] for a lesson of [subject]; [module] is that of its card, if any.
  Future<List<Json>> payLesson(
    Iterable<BlockReady> units,
    String session, {
    required double now,
    required String subject,
    required String? module,
  }) => pay(
    units,
    session,
    now: now,
    subject: subject,
    taughtOf: (_) => (subject: subject, module: module, activity: null),
  );

  /// What the rows of [kinds] pay on the day of [at], from all sources.
  int paidOn(double at, [Set<String> kinds = const {creditKind}]) {
    final day = localDay(at);
    return minutesBetween(ledger.paid(kinds), day.from, day.until);
  }

  /// The receipts, and when the last minute that paid was earned.
  Future<(List<Json>, double?)> _write(
    Iterable<BlockReady> units,
    String session,
    double now,
    Taught? Function(BlockReady last)? taughtOf,
  ) async {
    final paid = ledger.sessionMinutes(session);
    final rows = <Json>[];
    double? beatAt;
    for (final run in minuteRuns(
      units.where((unit) => !paid.contains(unit.block)),
    )) {
      final receipt = await ledger.credit(
        run.last,
        run.length,
        session,
        now: now,
        taught: taughtOf?.call(run.last) ?? untracked,
      );
      rows.add(_receiptRow(run, receipt));
      if (receipt.isRecorded) beatAt = run.last.endedAt;
      if (receipt.error == dailyCapError) break;
    }
    return (rows, beatAt);
  }
}

Json _receiptRow(List<BlockReady> run, CreditReceipt receipt) => {
  'block': run.last.block,
  'span': run.length,
  'checks_passed': run.last.checksPassed,
  'recorded': receipt.isRecorded,
  'minutes': receipt.minutes,
  'minutes_today': receipt.minutesToday,
  'entry_id': receipt.entryId,
  'error': receipt.error,
};

/// [units] in runs of minutes that follow each other and end on one day.
List<List<BlockReady>> minuteRuns(Iterable<BlockReady> units) {
  final runs = <List<BlockReady>>[];
  for (final unit in units) {
    final last = runs.lastOrNull?.last;
    if (last != null &&
        last.block + 1 == unit.block &&
        localDay(last.endedAt).day == localDay(unit.endedAt).day) {
      runs.last.add(unit);
    } else {
      runs.add([unit]);
    }
  }
  return runs;
}

Iterable<Json> _recorded(Iterable<Json> receipts) =>
    receipts.where((one) => pythonTruthOf(one['recorded']));

/// The minutes that the [receipts] of one session paid. An old one has no
/// `span` and paid [legacyMinutes].
int receiptMinutes(Iterable<Json> receipts) => _recorded(receipts).fold(
  0,
  (sum, one) =>
      sum +
      (one.containsKey('span')
          ? (one['minutes']! as num).toInt()
          : legacyMinutes),
);

/// The total of the day, as the newest of [receipts] saw it.
int receiptMinutesToday(Iterable<Json> receipts) =>
    _recorded(receipts).fold(0, (most, one) {
      final seen = one.containsKey('span')
          ? (one['minutes_today']! as num).toInt()
          : (one['units_today'] as num? ?? 0).toInt() * legacyMinutes;
      return seen > most ? seen : most;
    });
