/// The signed rows that go from one PC to the other are those of Python, and
/// the files that come out of them too.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/signed_state.dart';
import 'package:tutor_server/src/store.dart';

import 'subjects.dart';
import 'twin.dart';

const _cases = 150;
const _files = ['ledger', 'module_state', 'review_due'];

Json _row(String file) => {
  'kind': file,
  'entry_id': 'm${chance.nextInt(6)}',
  if (chance.nextInt(9) > 0) 'day': '2026-12-0${chance.nextInt(5) + 1}',
  'detail': chance.nextInt(12) == 0
      ? 'none'
      : {
          'subject': 'żółw',
          if (chance.nextInt(9) > 0) 'module': 'm${chance.nextInt(3)}',
          if (chance.nextInt(9) > 0)
            'at': chance.nextBool() ? chance.nextInt(4) : 1.5,
        },
};

Json _signed(Json row, String key) => {
  ...row,
  'hmac': rowSignature(row, utf8.encode(key)),
};

/// A PC with the key [name]; some of its rows are copies of [known], and some
/// are signed by nobody.
List<Json> _makePc(Directory root, String name, List<Json> known) {
  root.createSync(recursive: true);
  if (chance.nextInt(25) > 0) {
    File('${root.path}/key').writeAsStringSync('$name\n');
  }
  final all = <Json>[];
  for (final file in _files) {
    final rows = <Object?>[
      for (var at = chance.nextInt(7); at > 0; at--)
        switch (chance.nextInt(9)) {
          0 => 'text',
          1 => {..._row(file), 'hmac': '0' * 64},
          2 => _row(file),
          3 || 4 when known.isNotEmpty => known[chance.nextInt(known.length)],
          _ => _signed(_row(file), name),
        },
    ];
    all.addAll(rows.whereType());
    if (rows.isEmpty && chance.nextBool()) continue;
    File('${root.path}/$file.json').writeAsStringSync(
      chance.nextInt(40) == 0 ? '{' : jsonEncode({'entries': rows}),
    );
  }
  if (chance.nextBool()) {
    File('${root.path}/module_held.json').writeAsStringSync(
      const ['{"version": 1}', '{', 'null', '{"ż": [1.0, 2]}'][chance.nextInt(
        4,
      )],
    );
  }
  return all;
}

SignedState _stateOf(Directory root) => SignedState(
  LedgerPaths(folder: root, keyFile: File('${root.path}/key')),
  warn: printOnFailure,
);

Future<Object?> _said(Future<Object?> Function() act) async {
  try {
    return await act();
  } on LedgerError {
    return 'LedgerError';
  } on FormatException {
    return 'ValueError';
  }
}

void main() {
  test('both give out and take in the same rows', () async {
    final home = Directory.systemTemp.createTempSync('signed_twin');
    addTearDown(() => home.deleteSync(recursive: true));
    final cases = <Json>[];
    for (var at = 0; at < _cases; at++) {
      final from = Directory('${home.path}/from$at');
      final to = Directory('${home.path}/to$at');
      _makePc(to, 'other key', _makePc(from, 'main key', const []));
      await Process.run('cp', ['-r', to.path, '${home.path}/dart$at']);
      cases.add({
        'from': from.path,
        'to': to.path,
        'since': chance.nextBool() ? '' : '2026-12-03',
        if (chance.nextInt(20) == 0)
          'state': const <Object?>[
            <Object?>[],
            {'ledger': <Object?>[]},
            {
              'ledger': ['text'],
              'module_state': <Object?>[],
              'review_due': <Object?>[],
            },
          ][chance.nextInt(3)],
      });
    }
    final python = (await askPython('signed_state_twin.py', cases))! as List;
    var taken = 0;
    for (final (at, job) in cases.indexed) {
      final mine = _stateOf(Directory('${home.path}/dart$at'));
      final sent = await _said(
        () async =>
            _stateOf(Directory('${home.path}/from$at'))
                .export(since: job['since']! as String),
      );
      final state = job.containsKey('state') ? job['state'] : sent;
      final said = [
        sent,
        await _said(() => mine.absorb(state)),
        await _said(() => mine.absorb(state)),
      ];
      expect(jsonDecode(jsonEncode(said)), python[at], reason: 'case $at');
      expect(
        filesOf(mine.paths.folder),
        filesOf(Directory('${home.path}/to$at')),
        reason: 'case $at',
      );
      if (said[1] == true) taken++;
    }
    expect(taken, greaterThan(_cases ~/ 2));
  });

  test('the stamp changes with a file and with the first day', () {
    final home = Directory.systemTemp.createTempSync('signed_stamp');
    addTearDown(() => home.deleteSync(recursive: true));
    final state = _stateOf(home);
    final before = state.stamp('');
    expect(state.stamp(''), before);
    expect(state.stamp('2027'), isNot(before));
    File('${home.path}/review_due.json').writeAsStringSync('{}');
    expect(state.stamp(''), isNot(before));
  });
}
