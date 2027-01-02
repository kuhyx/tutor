/// The turns of the model, and how its program is started, as in Python.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:claude_agent/claude_agent.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/backend_mode.dart';
import 'package:tutor_server/src/choices.dart';
import 'package:tutor_server/src/claude_setup.dart';
import 'package:tutor_server/src/research_budget.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/turn.dart';
import 'package:tutor_server/src/turn_schema.dart';

import 'twin.dart';

final _random = Random(11);

T _one<T>(List<T> from) => from[_random.nextInt(from.length)];

Object? _text() => _one([
  'Why?',
  r'Explain it\nin your own words, `a\nb`. Why? And how? Say it.',
  '  a\u00a0b\n c ',
  '',
  'Zażółć 🦊?',
  7,
  null,
  'Is it A? Or B?',
]);

Object? _choices() => _one<Object?>([
  ['a', 'b', 'c'],
  [' one', 'two ', 'THREE'],
  ['same', 'SAME', 'other'],
  ['a', 'b'],
  ['a', 'b', 3],
  ['a', '', 'c'],
  ['x ' * 21, 'b', 'c'],
  <Object?>[],
  null,
]);

Object? _image() => _one<Object?>([
  'fox',
  '  ',
  {
    'terms': ['a', ' ', 'b', 4, 'c', 'd'],
  },
  {'terms': 'one'},
  {'terms': null},
  <String, Object?>{},
  {
    'picture': '1',
    'crop': [10, 20.126, 60, 80.33335],
  },
  {
    'picture': 'No. 2',
    'crop': [0, 0, 100, 100],
  },
  {
    'picture': 3,
    'crop': [0, 0, 5, 50],
  },
  {
    'picture': '1',
    'crop': [50, 0, 20, 50],
  },
  {
    'picture': '4',
    'crop': [0, 0, true, 50],
  },
  {
    'picture': 'x',
    'crop': [0, 0, 50, 50],
  },
  ['list', 'of', 'terms'],
  12,
]);

Object? _edit() => _one<Object?>([
  {'op': 'edit', 'card': ' c1 ', 'front': 'a  b\n', 'back': null, 'reason': 5},
  {
    'op': _one(['split', 'prereq', 'add']),
    'into': [
      {'front': 'F?', 'quote': ' q  q'},
      'junk',
      {'back': 3},
    ],
    'ids': ['a', ' ', 2],
  },
  {'op': 'requires', 'ids': 'no'},
  {'op': 'unknown'},
  'junk',
]);

Object? _reply() {
  final reply = <String, Object?>{
    'message': _one<Object?>(['hi', r' a\nb in your own words. ', 'x', 'y', 3]),
    'questions': [for (var n = _random.nextInt(4); n > 0; n--) _text()],
    'choices': _one<Object?>([
      [for (var n = 4; n > 0; n--) _choices()],
      [for (var n = 4; n > 0; n--) _choices()],
      null,
    ]),
    'low_effort': _one<Object?>([true, false, false, false, 'no']),
    'check': _one<Object?>([
      null,
      {'question': _text(), 'concept': 'c'},
      'junk',
    ]),
    'check_result': _one<Object?>([
      null,
      null,
      {'passed': true, 'feedback': 'f'},
      {'passed': 1},
    ]),
    'images': [for (var n = _random.nextInt(4); n > 0; n--) _image()],
    'diagram': _one([
      null,
      {'title': 't', 'circuits': <Object?>[]},
    ]),
    'shader': _one([
      null,
      {'title': 't', 'source': r'void main() {\n}'},
    ]),
    'figure': _one([
      null,
      {'title': 'f'},
    ]),
    'concepts_mastered': _one([
      <Object?>[],
      ['a', 2],
    ]),
    'card_done': _one<Object?>([true, false, 1, null]),
    'card_edits': [for (var n = _random.nextInt(3); n > 0; n--) _edit()],
  };
  if (_random.nextInt(9) == 0) reply.remove(_one([...reply.keys]));
  return reply;
}

List<List<String>> _sorted(List<List<String>> choices) => [
  for (final one in choices) [...one]..sort(),
];

Object? _read(Object? raw) {
  final TutorTurn turn;
  try {
    turn = TutorTurn.read(raw, random: _random, warn: printOnFailure);
  } on TurnError catch (error) {
    printOnFailure('$error');
    return 'refused: $error';
  }
  final choices = _sorted(turn.choices);
  final (questions, offered) = questionBoxes(turn.questions, choices, 'Why?');
  return {
    'message': turn.message,
    'low_effort': turn.isLowEffort,
    'questions': turn.questions,
    'choices': choices,
    'check': turn.check,
    'check_result': turn.checkResult,
    'images': turn.images,
    'crops': turn.crops,
    'diagram': turn.diagram,
    'shader': turn.shader,
    'figure': turn.figure,
    'concepts_mastered': turn.mastered,
    'card_done': turn.isCardDone,
    'card_edits': [for (final edit in turn.cardEdits) edit.fields],
    'extras': <String, Object?>{},
    'boxes': [questions, offered],
  };
}

List<Object?> _started(ClaudeOptions options) => [
  [
    for (final word in options.arguments)
      if (word.startsWith('--json-schema='))
        ['schema', jsonDecode(word.substring('--json-schema='.length))]
      else
        word,
  ],
  options.environment,
  options.folder,
];

void main() {
  test('replies are read and programs are started as in Python', () async {
    final data = Directory.systemTemp.createTempSync('tutor_turn');
    addTearDown(() => data.deleteSync(recursive: true));
    final turns = [
      for (var left = 600; left > 0; left--) _reply(),
      'text',
      <Object?>[],
      null,
    ];
    final tools = [
      for (final seconds in [0, 89, 90, 500])
        for (final tool in ['Bash', 'Task', 'Agent', 'StructuredOutput'])
          for (final kind in ['remote', 'worktree'])
            [
              seconds,
              {
                'tool_name': tool,
                'tool_input': {'isolation': kind},
              },
            ],
    ];
    final python =
        (await askPython('turn_twin.py', {
              'turns': turns,
              'tools': tools,
              'data': data.path,
            }))!
            as Json;
    expect(jsonEncode(turnSchema), jsonEncode(python['schema']));
    for (final (at, raw) in turns.indexed) {
      expect(
        _read(raw),
        (python['turns']! as List)[at],
        reason: 'turn $at: ${jsonEncode(raw)}',
      );
    }

    final setup = ClaudeSetup(
      environment: {
        'HOME': data.path,
        'TUTOR_DATA': data.path,
        'TUTOR_MODEL_CLI': '/bin/claude',
      },
      sandbox: '/sandbox.sh',
      warn: printOnFailure,
    );
    final free = onBackend(isFree: true, () => setup.research('free'));
    expect([
      _started(setup.isolated('-zażółć')),
      _started(setup.isolated('text', schema: null)),
      _started(ClaudeSetup.traced(setup.research('research'))),
      _started(setup.research('plain', isStructured: false)),
      _started(free),
    ], python['options']);

    var now = Duration.zero;
    final budget = ResearchBudget(now: () => now);
    List<Object?> ask() => [
      for (final [seconds, input] in tools)
        budget.beforeTool(
          ((int at) {
            now = Duration(seconds: at);
            return input as Json;
          })(seconds as int),
        ),
    ];
    final before = ask();
    now = Duration.zero;
    budget.start();
    expect([...before, ...ask()], python['hooks']);
  });
}
