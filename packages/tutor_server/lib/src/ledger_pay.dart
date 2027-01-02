/// What the signed minutes in the ledger pay, as earned_time reads them.
///
/// A minute on a LeetCode subject is of its own kind: leetcode-guard pays it,
/// and the bonus of the tutor and the bank of minutes never do.
library;

import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/theory_phase.dart';

/// A minute that pays the bonus.
const creditKind = 'credit';

/// A minute for leetcode-guard only.
const guardCreditKind = 'leetcode_theory';

/// The kinds that say a minute was paid already.
const Set<String> minuteKinds = {creditKind, guardCreditKind};

/// What a row without minutes pays.
const legacyMinutes = 15;

/// The most that the minutes of one day earn.
const earnerCapMinutes = 60;

/// The most minutes that the bank holds (`DOCS-contract-carry.md`).
const bankCap = 100;

/// The most that one day writes: what it earns and what it can bank.
const int dailyCapMinutes = earnerCapMinutes + bankCap;

/// The rows that pay: for each `entry_id` its end in seconds and its minutes.
typedef Paid = Map<String, (double endedAt, int minutes)>;

/// The kind of a minute on [subject].
String kindFor(String? subject) =>
    gatedSubjects.contains(subject) ? guardCreditKind : creditKind;

/// What [row] pays: 15 without `detail.minutes`, 0 when that is not valid.
int minutesOf(Json row) => switch (row['detail']) {
  final Json detail when detail.containsKey('minutes') =>
    switch (detail['minutes']) {
      final int minutes when minutes > 0 => minutes,
      _ => 0,
    },
  _ => legacyMinutes,
};

/// The rows of [kinds] that [key] signed. Of rows with the same id the
/// smallest counts.
Paid payingRows(
  List<Object?> rows,
  List<int> key, [
  Set<String> kinds = const {creditKind},
]) {
  final found = <String, (double, int)>{};
  for (final row in rows) {
    if (row
        case {
          'kind': final String kind,
          'detail': {'ended_at': final num ended},
        }
        when kinds.contains(kind) && rowIsGenuine(row as Json, key)) {
      final minutes = minutesOf(row);
      found.update(
        pythonStrOf(row['entry_id']),
        (old) => (ended.toDouble(), min(minutes, old.$2)),
        ifAbsent: () => (ended.toDouble(), minutes),
      );
    }
  }
  return found;
}

/// The minutes of [paid] that ended from [from] until before [until], at most
/// [dailyCapMinutes].
int minutesBetween(Paid paid, double from, double until) => min(
  dailyCapMinutes,
  paid.values.fold(
    0,
    (sum, row) => row.$1 >= from && row.$1 < until ? sum + row.$2 : sum,
  ),
);
