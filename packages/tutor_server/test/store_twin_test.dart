/// The store and the ledger: the same files and answers as in Python.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/store.dart';

import 'twin.dart';

const _names = ['OT', 'pętla', 'a b', '😀', 'x"y', ''];
const _ids = ['s1', 's2', 'sesja-ż'];
const List<String?> _before = [
  null,
  '{}',
  '[]',
  '{"mastered": {"OT": {"at": "x"}}, "more": [1, 2.0, 1e20, null, true]}',
  '{"cards_done": {"OT": {}}, "archived": {}, "repairs": {"OT": ""}}',
  ' {"repairs": {"pętla": "2026"}, "z": {"ż": "\u2028\u007f"}}\n',
];
const _ledgers = [
  '', '{}', '[]', 'null', '{"entries": {}}', '{"entries": []}', '{"entries"', //
  '{"entries": [1, "ż", {"a": [1.5, 1e-7]}], "version": 3}', //
  '{"entries": [NaN]} x',
];
const _keys = ['', ' \n', 'abc\n', '\t a b \r\n\u000b\u000c', '\u001cabc'];

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('tutor_store'));
  tearDown(() => folder.deleteSync(recursive: true));

  test('files and answers are as in Python', () async {
    final chance = Random(4);
    T one<T>(List<T> all) => all[chance.nextInt(all.length)];
    List<Object?> step() => switch (chance.nextInt(9)) {
      0 => ['mastered'],
      1 || 2 => [
        'master',
        [for (var at = chance.nextInt(4); at > 0; at--) one(_names)],
        one(_names),
        one(_ids),
      ],
      3 => ['finish_card', one(_names), one(_ids)],
      4 => ['unfinish_card', one(_names)],
      5 => ['archive', one(_ids)],
      6 => ['repaired', one(_names)],
      7 => ['mark_repaired', one(_names)],
      _ => [
        'log',
        one(_ids),
        {'kind': one(_names), 'n': chance.nextInt(9), 'at': 0.1, 'x': null},
      ],
    };
    final stores = [
      for (var at = 0; at < 300; at++)
        {
          'before': _before[at % _before.length],
          'steps': [
            for (var left = chance.nextInt(9); left >= 0; left--) step(),
            ['archived'],
          ],
        },
    ];
    final written = [
      for (final version in [null, 2])
        {
          'version': version,
          'rows': [
            {'minutes': 1.5, 'of': 'ż', 'sig': null},
            <Object?>[],
            <String, Object?>{},
          ],
        },
    ];

    final lock = File('${folder.path}/deep/er/ledger.lock');
    final python = await withLedger(
      lock,
      () async =>
          (await askPython('store_twin.py', {
                'folder': folder.path,
                'stores': stores,
                'ledgers': _ledgers,
                'written': written,
                'keys': _keys,
                'lock': lock.path,
              }))!
              as Json,
    );
    expect(python['here'], isNot(contains('/src/tutor/')));
    expect(python['locked'], isTrue, reason: 'Python must see our lock');

    for (final (at, one) in stores.indexed) {
      final ours = _run(Directory('${folder.path}/dart/$at'), one);
      expect(ours, (python['stores']! as List)[at], reason: jsonEncode(one));
    }

    final ledger = File('${folder.path}/ledger.json');
    expect([
      for (final text in _ledgers) _rows(ledger..writeAsStringSync(text)),
    ], python['ledgers']);
    expect(readRows(File('${folder.path}/none.json')), python['folder']);
    expect(() => readRows(File(folder.path)), throwsA(isA<LedgerError>()));

    final made = File('${folder.path}/deep/dart.json');
    expect([
      for (final one in written)
        () {
          writeRows(
            made,
            one['rows']! as List<Object?>,
            version: one['version'] as int?,
          );
          return [made.readAsStringSync(), made.statSync().mode & 0x1ff];
        }(),
    ], python['written']);

    final key = File('${folder.path}/key');
    expect([
      for (final text in _keys)
        readKey(key..writeAsStringSync(text), warn: fail),
    ], python['keys']);
    final said = <String>[];
    expect(readKey(File('${folder.path}/no_key'), warn: said.add), isNull);
    expect(said, hasLength(1));
  });

  test('a broken progress file is never replaced by an empty one', () {
    final store = Store(folder);
    store.progressFile.writeAsStringSync('{"mastered": ');
    expect(() => store.finishCard('a', 's'), throwsFormatException);
    expect(store.progressFile.readAsStringSync(), '{"mastered": ');
  });

  test('one writer waits for the other', () async {
    final lock = File('${folder.path}/ledger.lock');
    final order = <int>[];
    await [
      for (var at = 0; at < 3; at++)
        withLedger(lock, () async {
          order.add(at);
          await Future<void>.delayed(const Duration(milliseconds: 20));
          order.add(at);
        }),
    ].wait;
    expect(
      [for (var at = 0; at < 6; at += 2) order[at] == order[at + 1]],
      [true, true, true],
    );
  });
}

Object _rows(File ledger) {
  try {
    return readRows(ledger);
  } on LedgerError {
    return 'error';
  }
}

/// The answers of the steps and the files they left.
Object? _run(Directory root, Json one) {
  final store = Store(
    root,
    clock: () => DateTime.utc(2026, 12, 30, 10, 11, 12, 999),
  );
  if (one['before'] case final String before) {
    root.createSync(recursive: true);
    store.progressFile.writeAsStringSync(before);
  }
  final said = [
    for (final step in one['steps']! as List<List<Object?>>) _step(store, step),
  ];
  final files = [
    if (root.existsSync())
      ...root.listSync(recursive: true).whereType<File>().map((f) => f.path),
  ]..sort();
  return jsonDecode(
    jsonEncode([
      said,
      [
        for (final path in files)
          [path.substring(root.path.length + 1), File(path).readAsStringSync()],
      ],
    ]),
  );
}

Object? _step(Store store, List<Object?> step) {
  String text(int at) => step[at]! as String;
  switch (step.first) {
    case 'mastered':
      return store.mastered();
    case 'master':
      return store.master((step[1]! as List).cast<String>(), text(2), text(3));
    case 'finish_card':
      store.finishCard(text(1), text(2));
    case 'unfinish_card':
      store.unfinishCard(text(1));
    case 'archive':
      store.archive(text(1));
    case 'archived':
      return store.archived();
    case 'repaired':
      return store.isRepaired(text(1));
    case 'mark_repaired':
      store.markRepaired(text(1));
    case 'log':
      store.log(text(1), step[2]! as Json);
  }
  return null;
}
