/// Signs a review row again when it does not say what module it belongs to.
///
/// The guard of LeetCode cannot count such a minute. Rows never change, so the
/// answer is a second row with the same id, minutes and time that also has the
/// tags. Each reader pays an id once, at its smallest count, so the sum stays.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/ledger_pay.dart';
import 'package:tutor_server/src/store.dart';

/// What the row [entry] that ended at [ended] should say; null for nothing.
typedef TagFor = Taught? Function(String entry, double ended);

/// The activity of a review.
const review = 'review';

bool _isTagged(Json row) => switch (row['detail']) {
  {'subject': _, 'module': _, 'activity': review} => true,
  _ => false,
};

Json _tagged(Json row, Taught taught, List<int> key) {
  final twin = {...row}..remove('hmac');
  twin['detail'] = {
    ...row['detail']! as Json,
    'subject': ?taught.subject,
    'module': ?taught.module,
    'activity': ?taught.activity,
  };
  return twin..['hmac'] = rowSignature(twin, key);
}

List<Json> _missing(List<Object?> rows, TagFor tagFor, List<int> key) {
  final genuine = [
    for (final row in rows)
      if (row case {'kind': creditKind, 'detail': Map()})
        if (rowIsGenuine(row as Json, key)) row,
  ];
  final done = {
    for (final row in genuine)
      if (_isTagged(row)) row['entry_id'],
  };
  final fresh = <Json>[];
  for (final row in genuine) {
    final entry = row['entry_id'];
    final ended = (row['detail']! as Json)['ended_at'];
    if (done.contains(entry) || ended is! num) continue;
    final taught = tagFor(pythonStrOf(entry), ended.toDouble());
    // Without a module it would count as not tagged, and come back each time.
    if (taught?.module == null) continue;
    fresh.add(_tagged(row, taught!, key));
    done.add(entry);
  }
  return fresh;
}

/// Adds the rows that [tagFor] asks for to [ledger], and gives them. A second
/// time there are none. What fails goes to the log of the ledger.
Future<List<Json>> addTags(CreditLedger ledger, TagFor tagFor) async {
  final paths = ledger.paths;
  final key = readKey(paths.keyFile, warn: ledger.warn);
  if (key == null) return [];
  try {
    return await withLedger(paths.lock, () async {
      final rows = readRows(paths.ledger);
      final fresh = _missing(rows, tagFor, key);
      if (fresh.isNotEmpty) writeRows(paths.ledger, [...rows, ...fresh]);
      return fresh;
    });
  } on LedgerError catch (error) {
    ledger.warn('review rows not signed again with their module: $error');
  } on IOException catch (error) {
    ledger.warn('review rows not signed again with their module: $error');
  }
  return [];
}
