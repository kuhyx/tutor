/// The mock tests are those of Python.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:code_runner/code_runner.dart';
import 'package:focus_project/focus_project.dart';
import 'package:python_compat/python_compat.dart';
import 'package:sql_drills/sql_drills.dart' hide Example;
import 'package:test/test.dart';
import 'package:tutor_server/src/mock/paper_maker.dart';
import 'package:tutor_server/src/mock/paper_store.dart';
import 'package:tutor_server/src/mock/questions.dart';
import 'package:tutor_server/src/mock/sql_tasks.dart';
import 'package:tutor_server/src/relay/mock_handler.dart';
import 'package:tutor_server/src/store.dart';

import 'fake_desk.dart';
import 'handler_rig.dart';
import 'relay_rig.dart';
import 'subjects.dart';

String _id(int number) => number.toRadixString(16).padLeft(12, '0');

/// Gives always the same, so that the order of two talks does not matter.
class _Chance implements Random {
  const new(this.seed);

  final int seed;

  @override
  int nextInt(int max) => seed % max;

  @override
  Object? noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

Future<List<CaseResult>> _runCode(
  String language,
  String code,
  String starter,
  List<Example> examples,
) async {
  if (code.contains('no sandbox')) throw const RunnerError('no sandbox here');
  final isQuestion = starter.startsWith('def _probe');
  final (isRight, isBroken) = (code.contains('right'), code.contains('crash'));
  return [
    for (final one in examples)
      CaseResult(
        one,
        actual: isRight
            ? one.expected
            : [
                for (var at = 0; at < 60; at++) ...['ż', null, 1.5],
              ],
        ok: isQuestion ? !isBroken : isRight,
        stdout: ' ${code.length}\n',
        error: isBroken ? 'TypeError: ż' : null,
      ),
  ];
}

Object? _question(int at) => rarely(12)
    ? 'no question'
    : {
        'topic': one([' generators ', '', 'ż' * 60]),
        'code': one([
          'print($at)', 'print(${'1' * at})', 'crash $at', 'right', ' ', //
          if (rarely()) 'x' * 1300,
        ]),
        'wrong_outputs': rarely(12)
            ? 'none'
            : [
                for (var wrong = 0; wrong < 5; wrong++)
                  one([' a', 'b', 'c', 'd', '', 'e ', 4, 'f' * 170]),
              ],
      };

Json _replies() => {
  'questions': [
    {
      'questions': [for (var at = 0; at < 40; at++) _question(at)],
    },
    {'fail': 'the model is away'},
    {
      'questions': [for (var at = 0; at < 12; at++) _question(at)],
    },
    {'questions': <Object?>[]},
  ],
  'title': [
    for (final solution in ['SELECT 1;', 'refuse', 'no docker', ''])
      {
        'title': 'Żółw',
        'topic': 'joins',
        'task_md': 'Count them.',
        'schema_sql': 'CREATE TABLE a (b INT);',
        'reference_sql': solution,
      },
    {'fail': 'the model is away'},
  ],
};

Json _step(int mock) {
  final id = _id(mock);
  final task = one([
    for (var at = 1; at < 11; at++) 'mq$at',
    for (var often = 0; often < 3; often++) ...['pc1', 'sq1', 'sq2', 'sq3'],
    if (rarely()) 'sq9',
  ]);
  final answer = task.startsWith('mq')
      ? one(['0', '1', '2', '3', '9', 'x', ''])
      : one(['SELECT right', 'right', 'right', 'SELECT a', 'fails', ' ', '']);
  return switch (chance.nextInt(12)) {
    < 6 => {'op': 'answer', 'mock_id': id, 'task': task, 'answer': answer},
    6 => {'op': 'answer', 'mock_id': id, 'task': task, 'answer': '1', 'ts': 9},
    < 9 => {'op': 'run', 'mock_id': id, 'task': task, 'answer': answer},
    9 => {'op': 'next', 'mock_id': id, 'block': chance.nextInt(5)},
    10 => {'op': 'get', 'mock_id': id},
    _ => one([
      {'op': 'run', 'mock_id': id, 'answer': 'x'},
      {'op': 'next', 'mock_id': id},
      {'op': 'finish'},
      {'op': 'get', 'mock_id': 'f' * 12},
      {'op': 'run', 'task': 'mq1'},
    ]),
  };
}

Future<List<Object?>> _play(int seed, List<Json> requests) async {
  final rig = await RelayRig.open();
  final root = rig.lesson.root;
  void warn(String line) => rig.log('WARNING', line);
  final desk = FakeDesk(
    SqlDrills(environment: {'SQL_DRILLS_DATA': '${rig.home.path}/drills'}),
    (line) =>
        File('${rig.home.path}/asked.txt')
            .writeAsStringSync('${pythonJsonEncode(line)}\n', mode: .append),
  );
  final replies = _replies();
  final counts = <String, int>{};
  rig.lesson.model = (rules, ask, form) async {
    final name = (form['properties']! as Json).keys.first;
    File('${rig.home.path}/asked_$name.txt').writeAsStringSync(
      '${pythonJsonEncode([rules, ask, form])}\n',
      mode: .append,
    );
    final at = counts[name] = (counts[name] ?? -1) + 1;
    final all = replies[name]! as List<Object?>;
    final reply = jsonDecode(jsonEncode(all[at % all.length])) as Json;
    if (reply['fail'] case final String why) throw StateError(why);
    return reply;
  };
  final store = PaperStore(root, warn: warn);
  // One waits: what Dart made for later is good for Python too.
  await PaperMaker(
    store,
    Questions(root, warn: warn, runCode: _runCode),
    SqlTasks(desk, warn: warn),
    chance: _Chance(seed),
    newId: () => _id(99),
  ).stock(rig.ms);
  var made = 0;
  return await HandlerTwin(
    rig,
    fakes: 'mock_fakes_twin',
    env: const {
      'SQL_DRILLS_DATA': '~~/drills',
      'FOCUS_PROJECT_DATA': '~~/focus',
      'FOCUS_PROJECT_KEY': '~~/no_key',
      'FOCUS_PROJECT_LEETCODE_LEDGER': '~~/no_ledger',
      'KUHYTRACK_ENV': '~~/no_tracker',
    },
    more: {'replies': replies, 'seed': seed},
  ).check(
    MockHandler(
      desk,
      FocusProjects(
        directory: Directory('${rig.home.path}/focus'),
        keyFile: File('${rig.home.path}/no_key'),
        leetcodeLedger: File('${rig.home.path}/no_ledger'),
        trackerEnv: File('${rig.home.path}/no_tracker'),
        clock: () => DateTime.fromMillisecondsSinceEpoch(rig.ms),
        log: warn,
      ),
      runCode: _runCode,
      newId: () => _id(++made),
      chance: _Chance(seed),
    ).byKind,
    [
      for (final (at, body) in requests.indexed)
        (
          now: rig.lesson.now + 20.5 * at,
          kind: 'mock',
          body: body,
          writes: const <List<Object?>>[],
        ),
    ],
  );
}

void main() {
  test('a mock goes as in Python', () async {
    final seen = <String>{};
    for (var run = 0; run < 8; run++) {
      final said = await _play(chance.nextInt(1000000), [
        for (final minutes in [60, 5, 180, 47, 30, 16])
          {'op': 'start', 'minutes': minutes, if (!rarely(3)) 'blocks': true},
        for (var at = 0; at < 85; at++)
          _step(at < 50 || rarely() ? 99 : 1 + chance.nextInt(5)),
        for (final id in [99, 99, 1, 2, 3, 4, 5])
          {'op': 'finish', 'mock_id': _id(id)},
        {'op': 'get', 'mock_id': _id(99)},
      ]);
      for (final answer in said) {
        switch (answer) {
          case ['refused', _, final String why, _]:
            seen.add(why.split("'").first);
          case {'late': final bool isLate}:
            seen.add(isLate ? 'late' : 'in time');
          case {'percent': final int percent}:
            seen.add(percent > 0 ? 'a score' : 'no score');
          case {'examples': _}:
            seen.add('examples');
          case {'columns': _}:
            seen.add('rows');
          case {'notes': [_, ...]}:
            seen.add('notes');
        }
      }
    }
    expect(
      seen,
      containsAll([
        'late', 'in time', 'a score', 'no score', 'examples', 'rows', //
        'notes', 'unknown mock ', 'mock: unknown task ', 'mock: ',
        'mock: that section cannot start yet',
        'mock: only code and SQL tasks can be run',
      ]),
    );
  });
}
