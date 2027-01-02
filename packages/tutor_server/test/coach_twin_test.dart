/// The talks with the LeetCode coach are those of Python.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:code_runner/code_runner.dart';
import 'package:focus_project/focus_project.dart';
import 'package:python_compat/python_compat.dart';
import 'package:sql_drills/sql_drills.dart' hide Example;
import 'package:test/test.dart';
import 'package:tutor_server/src/coach/coach.dart';
import 'package:tutor_server/src/coach/coach_program.dart';
import 'package:tutor_server/src/coach/solution_run.dart';
import 'package:tutor_server/src/file_mode.dart';
import 'package:tutor_server/src/relay/coach_cards_handler.dart';
import 'package:tutor_server/src/relay/coach_handlers.dart';
import 'package:tutor_server/src/relay/coach_turn_handler.dart';
import 'package:tutor_server/src/sql/drill_desk.dart';
import 'package:tutor_server/src/store.dart';

import 'handler_rig.dart';
import 'kept_coach.dart';
import 'relay_rig.dart';
import 'subjects.dart';
import 'sync_rig.dart';

const _program = 'home/.local/bin/leetcode-coach';

String _id(int number) => number.toRadixString(16).padLeft(12, '0');

/// A database that does what the words of a query say.
class _Desk extends DrillDesk {
  new(super.drills);

  @override
  Future<List<RunResult>> problem(
    String statement,
    String sql,
    Dialect dialect,
  ) async {
    if (sql.contains('no docker')) throw const EngineError('no docker here');
    if (sql.contains('no examples')) {
      throw const NoExamplesError('no Output table');
    }
    RunResult got(
      List<List<String>> rows, {
      List<String> columns = const [],
      String? error,
      bool isRight = false,
    }) => RunResult(
      ok: error == null,
      error: error,
      columns: columns,
      rows: rows,
      expectedRows: const [
        ['1'],
      ],
      comparison: Comparison(match: isRight),
    );
    return [
      for (final word in sql.split(RegExp(r'\s+')))
        ...switch (word) {
          'right' => [
            got(
              const [
                ['1'],
              ],
              columns: const ['a'],
              isRight: true,
            ),
          ],
          'wrong' => [
            got(
              [
                for (var at = 0; at < 12; at++) ['ż', '2'],
              ],
              columns: const ['a', 'b'],
            ),
          ],
          'fails' => [got(const [], error: 'ERROR ${dialect.name}')],
          _ => const <RunResult>[],
        },
    ];
  }
}

Future<List<CaseResult>> _runCode(
  String language,
  String code,
  String starter,
  List<Example> examples,
) async {
  if (code.contains('no sandbox')) throw const RunnerError('no sandbox here');
  final isRight = code.contains('right');
  return [
    for (final one in examples)
      CaseResult(
        one,
        actual: isRight
            ? one.expected
            : [
                for (var at = 0; at < 60; at++) ...['ż', null, 1.5],
              ],
        ok: isRight,
        error: code.contains('crash') ? 'TypeError: ż' : null,
      ),
  ];
}

/// Serves each kind of question: it has the fields of all. One that [isGood]
/// is never refused.
Json _reply({required bool isGood}) => {
  'reply_md': one([
    if (isGood) ...[
      'Which number is missing?',
      'Look again. What is there?',
    ] else ...[
      'You want the indices. 🐢 Which part is unclear?', //
      'Look at the first number. What must the other one be?',
      'Trace the example.', 'In your code, what is `x` at the end?',
      'The result has one row too many. Why?', 'Good. Write the next step.',
      'Use an XOR here. What does it do?', 'Which one? And why?', 'No question',
      'The starter is:\n\n```\ndef twoSum(nums, target):\n```\n\nReady? Go?',
      'Try `SELECT revenue FROM Department`.\n\nWhat does it give?',
      if (rarely(3)) '',
    ],
  ]),
  'rung': one([
    '', '', '', '', //
    if (!isGood) ...['H0', 'H0', 'H1', 'H2', 'H3', if (rarely(4)) 'H7'],
  ]),
  'belief': one(['', '', ' Sorting keeps the indices. ', '🐢' * 210]),
  'mechanism_ok': rarely(2),
  'missing': one(['short list', 'the full step', 'why ż']),
  'retired': rarely(2),
  'entries': [
    for (final name in ['xor', 'DICT', 'hash map', 'Żółw', 'nothing', '^'])
      if (rarely(2)) name,
  ],
  'proposals': [
    for (final (name, properties) in [
      ('Heap', ['ordered']),
      ('heap of nothing', <String>[]),
      ('Xor', ['lookup']),
      ('Trie', ['lookup', 'made up']),
    ])
      if (rarely(2))
        {'name': name, 'aliases': <String>[], 'properties': properties},
  ],
  if (rarely(3)) 'local': 'gemma',
};

String _message() => one([
  'req: full list of it', 'REQ: short', 'req: ask the model please', //
  'req: odd', 'shape: id, jan_revenue', 'shape: id', 'shape: id and more',
  'def twoSum(a, b):\n  return []', 'SELECT id FROM Department', 'ok',
  'I keep the numbers that I saw, and look for the rest. żółw', 'hint',
  'Hint! ', 'write it', 'I don’t understand', 'nie rozumiem tego', 'stop!',
  'we are going in circles', 'Would an xor help here at all?',
  if (rarely(3)) 'reveal',
]);

(String, Json) _open(int at) => (
  'lc_open',
  switch (at) {
    0 => {'problem': 'two-sum'},
    1 => {'problem': 'reformat', 'lang': one(sqlLanguages)},
    2 => {
      'statement': one(['Count the żółw.', 'Output:\n| a |\n| 1 |']),
      if (rarely(2)) 'title': 'Mine',
      if (rarely(2)) 'lang': one([...sqlLanguages, ...codeLanguages]),
    },
    _ => one([
      <String, Object?>{},
      {
        'problem': one(['lookup', 'os', 'value']),
      },
      {'problem': 'two-sum', 'lang': 'mysql'},
      {'lc_id': _id(1 + chance.nextInt(4))},
    ]),
  },
);

(String, Json) _step(int talk) {
  final id = _id(talk);
  final code = one([
    'right', 'right', 'right', 'wrong', 'right wrong', 'crash fails', //
    'no examples no sandbox', if (rarely(2)) 'no docker', 'nothing',
  ]);
  return switch (chance.nextInt(16)) {
    < 6 => ('lc_turn', {'lc_id': id, 'text': _message()}),
    < 8 => ('lc_turn', {'lc_id': id, 'text': 'write it'}),
    < 11 => (
      'lc_run',
      {
        'lc_id': id,
        'lang': one([...sqlLanguages, 'python3', 'typescript', 'python3']),
        'code': code,
      },
    ),
    < 14 => (
      'lc_turn',
      {
        'lc_id': id,
        'text': rarely() ? 'A. B. C. D.' : 'Each number asks for its pair.',
        'intent': 'solved',
      },
    ),
    14 => ('lc_list', {}),
    _ => _cards(id),
  };
}

List<(String, Json)> _end(String id) => [
  ('lc_turn', {'lc_id': id, 'text': 'reveal'}),
  for (var at = 0; at < 4; at++)
    ('lc_turn', {'lc_id': id, 'text': 'It is a pair.', 'intent': 'solved'}),
  _cards(id),
  _cards(id),
];

(String, Json) _cards(String id) => (
  'lc_cards',
  {
    'lc_id': id,
    if (rarely(2))
      'confirm': [
        {
          'name': one(['Heap', 'nothing', 'Trie']),
          'aliases': ['queue'],
          'properties': ['lookup'],
        },
      ],
  },
);

final RegExp _eventId = RegExp(r'(eid\\": \\"\w{10})\w{16}');

/// The answers to [requests]. The model of one that [isCalm] makes no mistake.
///
/// With [isKept], one program serves all calls of a side: a talk makes 150,
/// and each start stops all tests that run in this process for a moment.
Future<List<Object?>> _play(
  List<(String, Json)> requests, {
  bool isCalm = false,
  bool isKept = false,
}) async {
  final rig = await RelayRig.open();
  changeFiles(rig.home, {
    _program: File('test/fake_coach.py').readAsStringSync(),
  });
  final program = '${rig.home.path}/$_program';
  makeExecutable(File(program));
  final replies = [
    for (var at = 0; at < 60; at++) _reply(isGood: isCalm || !rarely(3)),
  ];
  final asked = File('${rig.home.path}/asked.txt');
  var (answered, made) = (0, 0);
  rig.lesson.model = (rules, ask, form) async {
    asked.writeAsStringSync(
      '${pythonJsonEncode([rules, ask, form])}\n',
      mode: .append,
    );
    return jsonDecode(jsonEncode(replies[answered++ % replies.length])) as Json;
  };
  void warn(String line) => rig.log('WARNING', line);
  final projects = FocusProjects(
    directory: Directory('${rig.home.path}/focus'),
    keyFile: File('${rig.home.path}/no_key'),
    leetcodeLedger: File('${rig.home.path}/no_ledger'),
    trackerEnv: File('${rig.home.path}/no_tracker'),
    clock: () => DateTime.fromMillisecondsSinceEpoch(rig.ms),
    log: warn,
  );
  final coach = Coach(
    CoachProgram(
      Directory('${rig.home.path}/home'),
      warn: warn,
      start: isKept ? (await KeptCoach.start(program)).call : Process.start,
    ),
    File('${rig.lesson.root.path}/lc_toolbox.json'),
  );
  final desk = _Desk(
    SqlDrills(environment: {'SQL_DRILLS_DATA': '${rig.home.path}/drills'}),
  );
  return await HandlerTwin(
    rig,
    fakes: 'coach_fakes_twin',
    env: const {
      'HOME': '~~/home',
      'SQL_DRILLS_DATA': '~~/drills',
      'FOCUS_PROJECT_DATA': '~~/focus',
      'FOCUS_PROJECT_KEY': '~~/no_key',
      'FOCUS_PROJECT_LEETCODE_LEDGER': '~~/no_ledger',
      'KUHYTRACK_ENV': '~~/no_tracker',
    },
    more: {'replies': replies, 'kept': isKept},
  ).check(
    {
      ...CoachHandlers(
        coach,
        projects,
        SolutionRun(desk, warn: warn, runCode: _runCode),
        newId: () => _id(++made),
      ).byKind,
      ...CoachTurnHandler(coach, projects).byKind,
      ...CoachCardsHandler(coach, projects).byKind,
    },
    [
      for (final (at, (kind, body)) in requests.indexed)
        (
          now: rig.lesson.now + 100.5 * at,
          kind: kind,
          body: body,
          writes: const <List<Object?>>[],
        ),
    ],
    // The end of the id of an event is random.
    soften: (said) => said.replaceAllMapped(_eventId, (found) => '${found[1]}'),
  );
}

void main() {
  test('the turns of a problem run out', () async {
    final said = await _play(
      [
        _open(0),
        ('lc_turn', {'lc_id': _id(1), 'text': 'req: full'}),
        for (var at = 0; at < 20; at++)
          ('lc_turn', {'lc_id': _id(1), 'text': 'What is next, number $at?'}),
        ('lc_turn', {'lc_id': _id(1), 'text': 'reveal'}),
        ('lc_open', {'lc_id': _id(1)}),
      ],
      isCalm: true,
      isKept: true,
    );
    final late = said.whereType<Json>().where((one) => one['banner'] != null);
    expect(late, hasLength(4));
  });

  test('a talk goes as in Python', () async {
    final seen = <String, int>{};
    void count(String what) => seen[what] = (seen[what] ?? 0) + 1;
    for (var run = 0; run < 10; run++) {
      // The first one is short, and starts the program for each call.
      final isKept = run > 0;
      final said = await _play([
        for (var at = 0; at < (isKept ? 8 : 4); at++)
          _open(at < 6 ? at ~/ 2 : at),
        for (var at = 0; at < (isKept ? 48 : 6); at++) _step(1 + at ~/ 8),
        for (var talk = 1; talk < (isKept ? 7 : 2); talk++) ..._end(_id(talk)),
      ], isKept: isKept);
      for (final answer in said) {
        switch (answer) {
          case ['refused', final String code, final String why, _]:
            count('$code ${why.split(' ').take(3).join(' ')}');
          case final Json shown:
            for (final key in const [
              'held', 'choices', 'thread', 'no_examples', //
              'last_table', 'error', 'recent', 'anki',
            ]) {
              if (shown.containsKey(key)) count(key);
            }
            if (shown['exit'] case {'summary_md': _}) count('done');
            if (shown['cards'] case [_, ...]) count('cards');
            if (shown['refused'] case [_, ...]) count('refused entry');
            if (shown['model'] == 'gemma') count('local');
        }
      }
    }
    printOnFailure('$seen');
    for (final key in [
      'held', 'choices', 'thread', 'no_examples', 'error', //
      'recent', 'anki', 'done', 'cards', 'refused entry', 'local',
    ]) {
      expect(seen[key], greaterThan(0), reason: '$key in $seen');
    }
  });
}
