/// The drill asks, grades, logs and pays as in Python.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:test/test.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/distractors.dart';
import 'package:tutor_server/src/drill.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/unit_credit.dart';

import 'fake_curriculum.dart';
import 'quiz_files.dart';
import 'subjects.dart';
import 'twin.dart';

const _words = [
  'relay', 'panel', 'Żółw', 'timer', 'the', 'what', 'PLC', 'scan-cycle', //
  'ON', r'$\alpha + 1$', 'would', '\n', 'watchdog', 'ladder', '1234',
];

String _text(int most) =>
    [for (var left = 1 + chance.nextInt(most); left > 0; left--) one(_words)]
        .join(' ');

/// A question: the first card is asked with the others.
Json _inventQuestion() => {
  'seed': '${chance.nextInt(1 << 30)}',
  'cards': [
    for (var at = 0; at <= chance.nextInt(12); at++)
      {
        'id': 'c$at',
        'front': _text(12),
        'back': rarely() ? 'same' : _text(rarely(3) ? 70 : 9),
        'topic': one(['a', 'b']),
      },
  ],
};

List<Object?> _optionsOf(Json question) {
  final pool = [
    for (final card in (question['cards']! as List<Object?>).cast<Json>())
      DeckCard(
        id: card['id']! as String,
        front: card['front']! as String,
        back: card['back']! as String,
        source: 's',
        excerpt: 'e',
        topic: Topic('${card['topic']}', '', const []),
      ),
  ];
  final card = pool.first;
  final (shown, answer) = optionsFor(card, pool, question['seed']! as String);
  return [
    shown,
    answer,
    isGoodQuestion(card, shown),
    questionHeight(card.front, [card.back, ...shown]),
  ];
}

void main() {
  late Directory home;
  setUp(() => home = Directory.systemTemp.createTempSync('tutor_drill'));
  tearDown(() => home.deleteSync(recursive: true));

  test('the questions, the answers and the pay are those of Python', () async {
    final key = File('${home.path}/key')..writeAsStringSync('secret');
    final repo = Directory('../..');
    final deck = [
      for (final file
          in Directory('${repo.path}/subjects/automation/deck')
              .listSync()
              .whereType<File>()
              .where((file) => file.path.endsWith('.json')))
        for (final found in RegExp(
          '"id": "([^"]+)"',
        ).allMatches(file.readAsStringSync()))
          found[1]!,
    ];
    expect(deck, isNotEmpty);
    final drills = <Json>[];
    final mine = <Object?>[];
    final roots = <(Directory, Directory)>[];
    final seen = <String, int>{};
    for (var at = 0; at < 25; at++) {
      final python = Directory('${home.path}/python$at')..createSync();
      final root = Directory('${home.path}/dart$at')..createSync();
      roots.add((root, python));
      inventSubjects(python);
      var now = 1791000000.25 + chance.nextInt(200) * 7000;
      if (rarely(2)) {
        OutageLog(
          python,
          warn: fail,
        ).record('overloaded', now - 5, resetsAt: now + 100);
      }
      if (rarely(3)) {
        File('${python.path}/progress.json').writeAsStringSync(
          jsonEncode({
            'cards_done': {
              for (var left = 3; left > 0; left--)
                one(deck): {
                  'at': one(['2026-09-01T10:11:12+00:00', 'not a time']),
                },
            },
          }),
        );
      }
      for (final MapEntry(key: name, value: text) in filesOf(python).entries) {
        File('${root.path}$name')
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(text);
      }
      final drill = Drill(
        Store(root),
        fakeCurriculum(root, key: key, model: (_, _, _) => fail('no model')),
        repo,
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
      for (var step = 0; step < 24; step++) {
        now += one([1.5, 20, 45, 70, 700, if (rarely(6)) 90000]);
        if (step.isEven) {
          final subject = rarely(3) ? one(pickSubjects) : null;
          final asked = drill.next(subject, now);
          id = asked['prompt_id'] as String? ?? id;
          steps.add({'next': subject, 'id': id, 'at': now});
          said.add(asked);
          seen['asked'] =
              (seen['asked'] ?? 0) + (asked.containsKey('empty') ? 0 : 1);
          continue;
        }
        final choice = rarely(10) ? 4 : chance.nextInt(4);
        final which = rarely(10) ? 'stale' : id;
        steps.add({'id': which, 'choice': choice, 'at': now});
        try {
          final graded = await drill.answer(which, choice, now);
          said.add(graded);
          for (final name in ['correct', 'minute_credited']) {
            seen[name] =
                (seen[name] ?? 0) + (pythonTruthOf(graded[name]) ? 1 : 0);
          }
        } on RequestError catch (error) {
          said.add([
            if (error.code == .unknownPrompt) 'gone' else 'bad',
            error.message,
          ]);
        }
      }
      drills.add({'root': python.path, 'steps': steps});
      mine.add(said);
    }
    final questions = [for (var at = 0; at < 300; at++) _inventQuestion()];
    final twin =
        (await askPython('drill_twin.py', {
              'key': key.path, 'options': questions, 'drills': drills, //
            }))!
            as Json;
    expect(
      jsonDecode(jsonEncode([for (final one in questions) _optionsOf(one)])),
      twin['options'],
    );
    final theirs = twin['drills']! as List<Object?>;
    for (final (at, said) in mine.indexed) {
      expect(jsonDecode(jsonEncode(said)), theirs[at], reason: 'drill $at');
      final (root, python) = roots[at];
      expect(quizFiles(root), quizFiles(python), reason: 'drill $at');
    }
    expect(seen['asked'], greaterThan(150), reason: '$seen');
    expect(seen['correct'], greaterThan(20), reason: '$seen');
    expect(seen['minute_credited'], greaterThan(20), reason: '$seen');
  });
}
