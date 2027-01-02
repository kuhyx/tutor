/// The signed files of the tutor, from the PC that runs it to the other one.
///
/// Only one of two PCs runs the tutor, and the locks of the other one decide
/// from the files in its own data folder. Each PC has its own key, so a row of
/// one is never genuine on the other: it is signed again where it arrives. A
/// forged row is never sent.
///
/// A copy that the other PC signed may be here already. It is signed in its
/// place: leetcode-guard answers "cannot check" for a state file with a row
/// that is not genuine and that no newer one replaces.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/module_state.dart';
import 'package:tutor_server/src/review_due.dart';
import 'package:tutor_server/src/store.dart';

const _parts = ['ledger', 'module_state', 'review_due'];

/// All but the signature of [row].
Json _bodyOf(Json row) => {...row}..remove('hmac');

/// What makes two rows, or two files, the same.
String _textOf(Object? value) => pythonJsonEncode(value, sortKeys: true);

/// Gives the signed rows of this PC out and takes those of the other one in.
class SignedState {
  /// With the ledger at [paths]; [warn] gets what goes to the log.
  new(this.paths, {required this.warn});

  /// The ledger and the key.
  final LedgerPaths paths;

  /// Gets what goes to the log of the service.
  final void Function(String) warn;

  late final _learned = LearnedState(
    paths.folder,
    keyFile: paths.keyFile,
    warn: warn,
  );

  List<int> _needKey() =>
      readKey(paths.keyFile, warn: warn) ??
      (throw const LedgerError('no signing key'));

  List<Json> _genuineIn(File file, List<int> key) => [
    for (final row in readRows(file))
      if (row is Json && rowIsGenuine(row, key)) _bodyOf(row),
  ];

  /// The cards that hold a module, which nobody signs as they are only shown.
  Object? _held() {
    final file = _learned.heldFile;
    if (!file.existsSync()) return null;
    try {
      return pythonJsonDecodeBytes(file.readAsBytesSync());
    } on FormatException catch (error) {
      warn('the held cards are left out: ${error.message}');
      return null;
    } on FileSystemException catch (error) {
      warn('the held cards are left out: $error');
      return null;
    }
  }

  /// The genuine rows of this PC; of the ledger only the days from [since] on.
  ///
  /// Throws a [LedgerError] without a key or if a file has no rows.
  Json export({String since = ''}) {
    final key = _needKey();
    return {
      'ledger': [
        for (final row in _genuineIn(paths.ledger, key))
          if (pythonStrOf(row['day'] ?? '').compareTo(since) >= 0) row,
      ],
      'module_state': _genuineIn(_learned.file, key),
      'review_due': _genuineIn(reviewDueFile(paths.folder), key),
      'held': _held(),
    };
  }

  /// An ETag for [export] from [since] on, which reads none of the files.
  String stamp(String since) {
    final parts = [since];
    for (final file in [
      paths.ledger,
      _learned.file,
      reviewDueFile(paths.folder),
      _learned.heldFile,
    ]) {
      final stat = file.statSync();
      if (stat.type == .notFound) continue;
      final changed = stat.modified.microsecondsSinceEpoch;
      parts.add('${file.path}:$changed:${stat.size}');
    }
    final hash = sha256.convert(utf8.encode(parts.join('|')));
    return '"${hash.toString().substring(0, 20)}"';
  }

  /// Takes in [state], an [export] of the other PC; whether a file changed.
  ///
  /// Throws a [LedgerError] without a key or if a file here has no rows, and a
  /// [FormatException] if [state] is no export.
  Future<bool> absorb(Object? state) async {
    final theirs = _rowsOf(state);
    final key = _needKey();
    final isLedgerNew = await withLedger(
      paths.lock,
      () async => _replace(
        paths.ledger,
        (rows) => _merged(rows, theirs['ledger']!, key),
      ),
    );
    final isStateNew = withFileLock(_learned.lock, () {
      // By time, as the later of two rows of a module counts.
      final isNew = _replace(
        _learned.file,
        (rows) => _byTime(_merged(rows, theirs['module_state']!, key)),
        version: moduleStateVersion,
      );
      return _takeHeld((state! as Json)['held']) || isNew;
    });
    final isDueNew = withFileLock(
      reviewDueLock(paths.folder),
      () => _replace(
        reviewDueFile(paths.folder),
        (rows) => _newestDue(rows, theirs['review_due']!, key),
        version: reviewDueVersion,
      ),
    );
    return isLedgerNew || isStateNew || isDueNew;
  }

  bool _takeHeld(Object? held) {
    if (held == null || _textOf(held) == _textOf(_held())) return false;
    writePrivate(_learned.heldFile, held);
    return true;
  }
}

Map<String, List<Json>> _rowsOf(Object? state) => {
  for (final part in _parts)
    part: switch (state) {
      final Json all => switch (all[part]) {
        final List<Object?> rows when rows.every((row) => row is Json) =>
          rows.cast(),
        _ => throw const FormatException('not a signed state'),
      },
      _ => throw const FormatException('not a signed state'),
    },
};

bool _replace(
  File file,
  List<Object?> Function(List<Object?> rows) change, {
  int? version,
}) {
  final rows = readRows(file);
  final made = change(rows);
  if (_textOf(made) == _textOf(rows)) return false;
  writeRows(file, made, version: version);
  return true;
}

Json _signed(Json row, List<int> key) {
  final body = _bodyOf(row);
  return body..['hmac'] = rowSignature(body, key);
}

/// [rows] with each of [theirs] in it once, signed with [key].
List<Object?> _merged(List<Object?> rows, List<Json> theirs, List<int> key) {
  final wanted = {for (final row in theirs) _textOf(_bodyOf(row)): row};
  final isMine = [
    for (final row in rows) row is Json && rowIsGenuine(row, key),
  ];
  final have = {
    for (final (at, row) in rows.indexed)
      if (isMine[at]) _textOf(_bodyOf(row! as Json)),
  };
  return [
    for (final (at, row) in rows.indexed)
      if (isMine[at] || row is! Json)
        row
      else if (wanted[_textOf(_bodyOf(row))] case final genuine?) ...[
        if (have.add(_textOf(_bodyOf(row)))) _signed(genuine, key),
      ] else
        row,
    for (final MapEntry(key: text, value: row) in wanted.entries)
      if (!have.contains(text)) _signed(row, key),
  ];
}

double _timeOf(Object? row) => switch (row) {
  {'detail': {'at': final num at}} => at.toDouble(),
  _ => 0,
};

List<Object?> _byTime(List<Object?> rows) {
  final sorted = rows.indexed.toList()
    ..sort((one, other) {
      final byTime = _timeOf(one.$2).compareTo(_timeOf(other.$2));
      return byTime != 0 ? byTime : one.$1.compareTo(other.$1);
    });
  return [for (final (_, row) in sorted) row];
}

/// The newest row of each module. One that is not genuine goes: with it
/// nothing in the file could be checked, without it only its module.
List<Object?> _newestDue(List<Object?> rows, List<Json> theirs, List<int> key) {
  final best = <(String, String), Json>{};
  for (final row in [
    for (final row in rows)
      if (row is Json && rowIsGenuine(row, key)) row,
    for (final row in theirs) _signed(row, key),
  ]) {
    if (row['detail'] case final Json detail) {
      final module = (
        pythonStrOf(detail['subject']),
        pythonStrOf(detail['module']),
      );
      final known = best[module];
      if (known == null || _timeOf(row) > _timeOf(known)) best[module] = row;
    }
  }
  return [...best.values];
}
