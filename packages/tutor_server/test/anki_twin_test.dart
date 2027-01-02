/// The Anki reviews that count and what they pay, against Python, on made-up
/// collections and on a look at the one of the user.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/anki/anki_pay.dart';
import 'package:tutor_server/src/anki/anki_watch.dart';
import 'package:tutor_server/src/anki/collection.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/unit_credit.dart';

import 'subjects.dart';
import 'twin.dart';

const _cases = 24;

/// Some day at noon.
const double _noon = 1790000000;

const _tables = '''
PRAGMA journal_mode = WAL;
CREATE TABLE decks (id INTEGER PRIMARY KEY, name TEXT NOT NULL COLLATE unicase);
CREATE UNIQUE INDEX deck_names ON decks (name);
CREATE TABLE cards (id INTEGER PRIMARY KEY, did INTEGER);
CREATE TABLE revlog (id INTEGER PRIMARY KEY, cid INTEGER, type INTEGER,
  time INTEGER);
INSERT INTO decks VALUES (1, 'Default'), (2, 'LeetCode'),
  (3, 'LeetCode' || char(31) || 'graphs'), (4, 'LeetCodes'), (5, 'Ćwiczenia');
INSERT INTO cards VALUES (1, 1), (2, 2), (3, 3), (4, 4), (5, 5);
''';

Database _collection(File file) {
  file.parent.createSync(recursive: true);
  return sqlite3.open(file.path)
    ..createCollation(name: 'unicase', function: unicase)
    ..execute(_tables);
}

/// Answers in the three days before [now]; cards of each deck, and entries of
/// each kind.
void _answer(Database db, double now, int count) {
  for (var at = 0; at < count; at++) {
    db.execute('INSERT OR IGNORE INTO revlog VALUES (?, ?, ?, ?)', [
      (now * 1000).truncate() - chance.nextInt(3 * 86400000),
      1 + chance.nextInt(6), // card 6 is gone
      chance.nextInt(6),
      if (rarely(20)) -5 else chance.nextInt(60000),
    ]);
  }
}

void _breakDown(Directory root, double now) {
  final lines = [
    for (var at = chance.nextInt(6); at > 0; at--)
      jsonEncode({
        'start': now.truncate() - chance.nextInt(3 * 86400),
        'end': now.truncate() + chance.nextInt(7200) - 3600,
        'reason': one(['rate_limit', 'overloaded', 'network', 'odd']),
      }),
  ];
  File('${root.path}/unavailable.jsonl')
      .writeAsStringSync([for (final line in lines) '$line\n'].join());
}

AnkiPay _payer(Directory root, File collection, File key) => AnkiPay(
  AnkiCollection(collection, warn: printOnFailure),
  outages: OutageLog(root, warn: printOnFailure),
  credit: UnitCredit(
    CreditLedger(
      LedgerPaths(folder: root, keyFile: key),
      warn: printOnFailure,
    ),
  ),
);

Future<Object> _orRefused(Future<Object> Function() ask) async {
  try {
    return await ask();
  } on AnkiError catch (error) {
    printOnFailure('refused: $error');
    return 'refused';
  }
}

Future<Object> _found(AnkiPay pay, double since) => _orRefused(
  () async => [
    for (final one in await pay.collection.reviews(since))
      [one.id, one.spentMs],
  ],
);

Directory _home() {
  final home = Directory.systemTemp.createTempSync('anki_twin');
  addTearDown(() => home.deleteSync(recursive: true));
  return home;
}

void main() {
  test('pays the same minutes as Python', () async {
    final home = _home();
    final key = File('${home.path}/key')..writeAsStringSync('secret');
    final cases = <Json>[];
    for (var at = 0; at < _cases; at++) {
      final now = _noon + chance.nextInt(86400);
      final root = Directory('${home.path}/python$at')..createSync();
      _breakDown(root, now);
      final own = Directory('${home.path}/dart$at')..createSync();
      File('${root.path}/unavailable.jsonl')
          .copySync('${own.path}/unavailable.jsonl');
      final file = File('${home.path}/anki$at/collection.anki2');
      if (at == 1) {
        file
          ..createSync(recursive: true)
          ..writeAsStringSync('this is no database ' * 99);
      } else if (at == 2) {
        file.parent.createSync();
        sqlite3.open(file.path)
          ..execute('CREATE TABLE other (id)')
          ..close();
      } else if (at > 2) {
        final db = _collection(file);
        addTearDown(db.close); // open meanwhile, as the sync server has it
        _answer(db, now, chance.nextInt(120));
      }
      cases.add({
        'root': root.path, 'collection': file.path, 'now': now, //
        'since': now - chance.nextInt(200000),
      });
    }
    final twin = await askPython('anki_twin.py', {
      'key': key.path,
      'cases': cases,
    });
    var paid = 0;
    for (final (at, job) in cases.indexed) {
      final own = Directory('${home.path}/dart$at');
      final pay = _payer(own, File(job['collection']! as String), key);
      final now = job['now']! as double;
      final said = [
        await _found(pay, job['since']! as double),
        await _orRefused(() => pay.status(now)),
        await _orRefused(() => pay.status(now + 1)),
      ];
      expect(
        jsonDecode(jsonEncode(said)),
        _sameSync((twin! as List<Object?>)[at]! as List<Object?>, said),
        reason: 'case $at: $job',
      );
      expect(
        filesOf(own),
        filesOf(Directory(job['root']! as String)),
        reason: 'case $at',
      );
      if (said[1] case {'credited_today_min': final int many}) paid += many;
    }
    expect(paid, isPositive);
  });

  test('finds the same reviews in the collection of the user', () async {
    final live = AnkiCollection.ofUser(
      Platform.environment,
      warn: printOnFailure,
    );
    if (!live.file.existsSync()) return markTestSkipped('no Anki here');
    final home = _home();
    final twin = await askPython('anki_twin.py', {
      'key': '${home.path}/key',
      'cases': [
        {
          'root': home.path, 'collection': live.file.path, //
          'now': _noon, 'since': 0,
        },
      ],
    });
    final found = [
      for (final one in await live.reviews(0)) [one.id, one.spentMs],
    ];
    expect(found, isNotEmpty);
    expect(found, ((twin! as List<Object?>).single! as List<Object?>).first);
  });

  test('pays at the start, after each sync, and when a folder comes', () async {
    final home = _home();
    final file = File('${home.path}/anki/collection.anki2');
    var passes = 0;
    final watch = AnkiWatch(
      AnkiCollection(file, warn: printOnFailure),
      () async => passes++,
      again: const Duration(milliseconds: 30),
    )..start();
    Future<void> settle(int wanted) async {
      for (var left = 100; left > 0 && passes < wanted; left--) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }

    final db = _collection(file);
    addTearDown(db.close);
    await settle(1);
    final first = passes;
    expect(first, isPositive);
    _answer(db, _noon, 5);
    await settle(first + 1);
    final second = passes;
    expect(second, greaterThan(first));
    File('${file.parent.path}/media.db').writeAsStringSync('other');
    await settle(0);
    expect(passes, second);
    await watch.stop();
    _answer(db, _noon, 5);
    await settle(0);
    expect(passes, second);
  });
}

/// Dart reads the time of a file in microseconds, Python in nanoseconds.
List<Object?> _sameSync(List<Object?> said, List<Object?> mine) => [
  for (final (at, one) in said.indexed)
    if ((one, mine[at])
        case (
          {'last_sync_at': final double python},
          {'last_sync_at': final double dart},
        )
        when (python - dart).abs() < 2e-6)
      {...one! as Json, 'last_sync_at': dart}
    else
      one,
];
