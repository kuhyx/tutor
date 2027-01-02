/// The lock reads the ledger as the one in Python, and comes when it must.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:focus_project/focus_project.dart' show FocusProjects;
import 'package:gatelock/gatelock.dart';
import 'package:python_compat/python_compat.dart'
    show Day, rowSignature, secondsOf;
import 'package:test/test.dart';
import 'package:tutor_server/src/earned_with.dart';
import 'package:tutor_server/src/gate/gate_progress.dart';
import 'package:tutor_server/src/gate/gate_starter.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/program/tutor_program.dart';

import 'twin.dart';

const _key = 'a key of this test';
final Day _today = Day.of(DateTime(2027, 1, 2));

LedgerPaths _pathsOf(Directory folder) =>
    LedgerPaths(folder: folder, keyFile: File('${folder.path}/key'));

/// A ledger with [minutes] on each day, and now and then a row that is forged.
void _fill(Directory folder, Map<Day, int> minutes, {Random? random}) {
  File('${folder.path}/key').writeAsStringSync(_key);
  final rows = [
    for (final (index, MapEntry(key: day, value: count))
        in minutes.entries.indexed)
      () {
        final row = <String, Object?>{
          'kind': random != null && random.nextInt(9) == 0 ? 'note' : 'credit',
          'entry_id': 'x-m$index',
          'day': '$day',
          'detail': {
            'minutes': count,
            'ended_at': secondsOf(day.start) + 43200,
          },
        };
        final isForged = random != null && random.nextInt(9) == 0;
        return row
          ..['hmac'] = isForged ? 'no' : rowSignature(row, utf8.encode(_key));
      }(),
  ];
  File('${folder.path}/ledger.json')
      .writeAsStringSync(jsonEncode({'entries': rows}));
}

Directory _folder() {
  final folder = Directory.systemTemp.createTempSync('tutor_gate');
  addTearDown(() => folder.deleteSync(recursive: true));
  return folder;
}

/// A starter over [folder] at noon that only writes down what it does.
GateStarter _starter(
  Directory folder,
  List<String> done, {
  bool hasScreen = true,
  MorningSkip? skip,
  DateTime? lockdown,
}) => GateStarter(
  paths: _pathsOf(folder),
  earned: earnedWith(
    FocusProjects(
      directory: Directory('${folder.path}/projects'),
      keyFile: File('${folder.path}/key'),
      log: done.add,
    ),
  ),
  warn: done.add,
  clock: () => DateTime(2027, 1, 2, 12),
  waitForScreen: ({limit}) async {
    done.add('wait ${limit?.inSeconds}');
    return hasScreen;
  },
  skip: ({required wait}) async => skip,
  lockdown: () => lockdown,
  show: ({required isDay, required isProduction}) async {
    done.add('show $isDay $isProduction');
    return 10;
  },
);

void main() {
  test('the progress of random ledgers is that of Python', () async {
    final random = Random(20270102);
    final cases = <Map<String, String>>[];
    for (var round = 0; round < 60; round++) {
      final folder = _folder();
      final day = _today + (random.nextInt(60) - 40);
      _fill(folder, {
        for (var back = 0; back < random.nextInt(50); back++)
          day - back: random.nextInt(130),
      }, random: random);
      switch (random.nextInt(12)) {
        case 0:
          File('${folder.path}/ledger.json').deleteSync();
        case 1:
          File('${folder.path}/ledger.json').writeAsStringSync('{"entries": [');
        case 2:
          File('${folder.path}/key').deleteSync();
      }
      cases.add({'folder': folder.path, 'day': '$day'});
    }
    final said = await askPython('gate_twin.py', cases);
    final own = [
      for (final one in cases)
        switch (readProgress(
          _pathsOf(Directory(one['folder']!)),
          Day.parse(one['day']!),
          warn: (_) {},
        )) {
          null => null,
          (:final minutes, :final quota, :final paid) => [minutes, quota, paid],
        },
    ];
    expect(own, said);
    expect(own, contains(null));
    expect(own.nonNulls.map((one) => one.last), containsAll([true, false]));
  });

  test('a paid evening has no window', () async {
    final folder = _folder();
    _fill(folder, {_today: 600});
    final done = <String>[];
    expect(await _starter(folder, done).evening(isProduction: true), 0);
    expect(done.single, contains('no window'));
  });

  test('an unpaid evening shows the window and gives its code', () async {
    final folder = _folder();
    _fill(folder, {_today: 1});
    final done = <String>[];
    expect(await _starter(folder, done).evening(isProduction: true), 10);
    expect(done, ['wait 10', 'show false true']);
  });

  test('a ledger that cannot be read locks', () async {
    final done = <String>[];
    expect(await _starter(_folder(), done).evening(isProduction: false), 10);
    expect(done.last, 'show false false');
  });

  test('without a screen there is no window', () async {
    final folder = _folder();
    _fill(folder, {_today: 1});
    final done = <String>[];
    final starter = _starter(folder, done, hasScreen: false);
    expect(await starter.evening(isProduction: true), EveningExit.noX);
    expect(done, hasLength(2));
  });

  test('the day waits for the login without a limit, then locks', () async {
    final folder = _folder();
    _fill(folder, {_today: 1});
    final done = <String>[];
    expect(await _starter(folder, done).day(isProduction: true), 10);
    expect(done, ['wait null', 'wait 10', 'show true true']);
  });

  test('a good morning and the night lockdown hold the day', () async {
    final folder = _folder();
    _fill(folder, {_today: 1});
    for (final (skip, lockdown, why) in [
      (MorningSkip('ok', DateTime(2027, 1, 2, 13)), null, 'ok session'),
      (null, DateTime(2027, 1, 2, 22, 5), 'night lockdown locked at 22:05'),
    ]) {
      final done = <String>[];
      final starter = _starter(folder, done, skip: skip, lockdown: lockdown);
      expect(await starter.day(isProduction: true), 0);
      expect(done, ['wait null', contains(why)]);
    }
  });

  test('a wrong use of the command gives 2', () async {
    for (final words in [
      <String>[],
      ['--day', '--evening'],
    ]) {
      final code = await runTutor(
        ['gate', ...words],
        environment: {'HOME': _folder().path},
        repo: Directory.current,
        say: (_) {},
        warn: (_) {},
      );
      expect(code, 2);
    }
  });
}
