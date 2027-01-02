/// The reading shows, writes and pays as in Python.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/read_mode.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/unit_credit.dart';

import 'fake_curriculum.dart';
import 'quiz_files.dart';
import 'subjects.dart';
import 'twin.dart';

void main() {
  late Directory home;
  setUp(() => home = Directory.systemTemp.createTempSync('tutor_read'));
  tearDown(() => home.deleteSync(recursive: true));

  test('the cards, the events and the pay are those of Python', () async {
    final key = File('${home.path}/key')..writeAsStringSync('secret');
    final cases = <Json>[];
    final mine = <Object?>[];
    final roots = <(Directory, Directory)>[];
    final seen = <String, int>{};
    void count(String name, {bool when = true}) =>
        seen[name] = (seen[name] ?? 0) + (when ? 1 : 0);
    for (var at = 0; at < 300; at++) {
      final python = Directory('${home.path}/python$at')..createSync();
      final root = Directory('${home.path}/dart$at')..createSync();
      roots.add((root, python));
      // A card that is due stops the reading: few subjects, and some days
      // before most answers are due again.
      inventSubjects(python, rarely(3) ? pickSubjects : [one(pickSubjects)]);
      for (final MapEntry(key: name, value: text) in filesOf(python).entries) {
        File('${root.path}$name')
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(text);
      }
      var now = firstTime / 1000 + one([0, 3600, 90000, 1000000]) + 0.5;
      final reading = ReadMode(
        Store(root),
        fakeCurriculum(
          root,
          key: key,
          model: (_, _, _) => fail('no model'),
          clock: () => (now * 1000).truncate(),
        ),
        UnitCredit(
          CreditLedger(
            LedgerPaths(folder: root, keyFile: key),
            warn: printOnFailure,
          ),
        ),
      );
      final steps = <Json>[];
      final said = <Object?>[];
      var id = 'none';
      for (var step = 0; step < 16; step++) {
        now += one([1.5, 20, 45, 70, 700, if (rarely(6)) 90000]);
        if (step.isEven) {
          final subject = rarely(3) ? one(pickSubjects) : null;
          final shown = reading.next(subject, now);
          id = shown['prompt_id'] as String? ?? id;
          steps.add({'next': subject, 'id': id, 'at': now});
          said.add(shown);
          count('shown', when: shown.containsKey('card'));
          count('held', when: shown.containsKey('retained_due'));
          continue;
        }
        final rating = rarely(12) ? "it's" : one(['got_it', 'again']);
        final which = rarely(12) ? 'stale' : id;
        steps.add({'id': which, 'rating': rating, 'at': now});
        try {
          final rated = await reading.rate(which, rating, now);
          said.add(rated);
          count(rating);
          count('paid', when: pythonTruthOf(rated['minute_credited']));
        } on RequestError catch (error) {
          said.add([
            if (error.code == .unknownPrompt) 'gone' else 'bad',
            error.message,
          ]);
        }
      }
      cases.add({'root': python.path, 'steps': steps});
      mine.add(said);
    }
    final twin =
        (await askPython('read_twin.py', {'key': key.path, 'cases': cases}))!
            as List<Object?>;
    for (final (at, said) in mine.indexed) {
      expect(jsonDecode(jsonEncode(said)), twin[at], reason: 'case $at');
      final (root, python) = roots[at];
      expect(quizFiles(root), quizFiles(python), reason: 'case $at');
    }
    for (final name in ['shown', 'held', 'got_it', 'again', 'paid']) {
      expect(seen[name], greaterThan(5), reason: '$seen');
    }
  });
}
