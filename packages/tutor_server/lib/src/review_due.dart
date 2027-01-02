/// The review queue of each module as signed times, which leetcode-guard
/// counts without the tutor (`DOCS-contract-review-due.md`).
///
/// The file keeps one row for each module: a new one takes its place.
library;

import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/learning_fold.dart';
import 'package:tutor_server/src/learning_log.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/module_rows.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';

/// The `kind` of such a row.
const reviewDueKind = 'review_due';

/// The version of the file.
const reviewDueVersion = 1;

final _digits = RegExp(r'^[0-9]+$');

/// The rows in the data folder [root].
File reviewDueFile(Directory root) => File('${root.path}/review_due.json');

/// What a writer of them holds.
File reviewDueLock(Directory root) => File('${root.path}/review_due.lock');

/// Each module of the plan of [subject] with the times in ms, sorted, at which
/// its cards are due. An archived subject has no such cards.
Map<String, List<int>> dueTimes(SubjectStore store, String subject) {
  final out = <String, List<int>>{
    for (final module in store.plan(subject)?.modules ?? const <Module>[])
      module.id: [],
  };
  final events = LearningLog(store.root, warn: store.warn).read();
  final fold = foldEvents(events)..leaveOut(archivedSubjects(events));
  for (final MapEntry(key: id, value: card) in store.cards(subject).entries) {
    if (card.isSuspended) continue;
    final state = fold.card(subject, id);
    if (state.memory case final memory?
        when !state.flagRevs.contains(card.rev)) {
      out[card.module]?.add(memory.due.millisecondsSinceEpoch);
    }
  }
  return {for (final MapEntry(:key, :value) in out.entries) key: value..sort()};
}

/// The due times of each module; null when a row is not signed by [key], as
/// that row may be the one with the due cards.
Map<ModuleRef, List<int>>? readDue(List<Object?> rows, List<int> key) {
  final best = <ModuleRef, (num at, List<int> due)>{};
  for (final row in rows) {
    if (row is! Json || !rowIsGenuine(row, key)) return null;
    if (row
        case {
          'kind': reviewDueKind,
          'detail': {
            'subject': final String subject,
            'module': final String module,
            'due_ms': final List<Object?> due,
            'at': final num at,
          },
        }
        when due.every((time) => time is int)) {
      final ref = (subject, module);
      if (best[ref] case (final before, _) when at < before) continue;
      best[ref] = (at, due.cast<int>());
    }
  }
  return {
    for (final MapEntry(key: ref, value: (_, due)) in best.entries) ref: due,
  };
}

String _entryId(Object? row) =>
    row is Json ? pythonStrOf(row['entry_id'] ?? '') : '';

/// `due:SUBJECT:MODULE:` of [row]; empty when it has none.
String _prefixOf(Object? row) {
  final id = _entryId(row);
  return id.substring(0, id.lastIndexOf(':') + 1);
}

/// The number of [row] when it is one of [prefix], else 0.
int _numberOf(Object? row, String prefix) {
  if (_prefixOf(row) != prefix) return 0;
  final number = _entryId(row).substring(prefix.length);
  return _digits.hasMatch(number) ? int.parse(number) : 0;
}

bool _isSame(List<int>? one, List<int> other) =>
    one != null &&
    one.length == other.length &&
    one.indexed.every((row) => other[row.$1] == row.$2);

/// Writes a row for each module of [subject] whose times changed, at [at] in
/// seconds. Gives the new rows. Throws a [LedgerError] when the file is there
/// but is not one of these.
List<Json> updateDue(
  SubjectStore store,
  String subject,
  double at,
  List<int> key,
) => withFileLock(reviewDueLock(store.root), () {
  final file = reviewDueFile(store.root);
  final rows = readRows(file);
  final known = readDue(rows, key) ?? const {};
  final fresh = <Json>[];
  for (final MapEntry(key: module, value: due) in dueTimes(
    store,
    subject,
  ).entries) {
    if (_isSame(known[(subject, module)], due)) continue;
    final prefix = 'due:$subject:$module:';
    final last = rows.fold(0, (last, row) => max(last, _numberOf(row, prefix)));
    final row = <String, Object?>{
      'kind': reviewDueKind,
      'entry_id': '$prefix${last + 1}',
      'day': '${dayOfSeconds(at)}',
      'detail': {'subject': subject, 'module': module, 'due_ms': due, 'at': at},
    };
    fresh.add(row..['hmac'] = rowSignature(row, key));
  }
  if (fresh.isNotEmpty) {
    final gone = {for (final row in fresh) _prefixOf(row)};
    writeRows(file, [
      ...rows.where((row) => !gone.contains(_prefixOf(row))),
      ...fresh,
    ], version: reviewDueVersion);
  }
  return fresh;
});
