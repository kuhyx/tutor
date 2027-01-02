/// The SQL drills, their hints and the guided lessons are those of Python.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:focus_project/focus_project.dart';
import 'package:python_compat/python_compat.dart';
import 'package:sql_drills/sql_drills.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/relay/sql_coach_handlers.dart';
import 'package:tutor_server/src/relay/sql_handlers.dart';
import 'package:tutor_server/src/relay/sql_lesson_handler.dart';
import 'package:tutor_server/src/sql/bank.dart';
import 'package:tutor_server/src/sql/card_seeder.dart';
import 'package:tutor_server/src/sql/lesson_plan.dart';
import 'package:tutor_server/src/sql/pack/pack.dart';
import 'package:tutor_server/src/store.dart';

import 'difference.dart';
import 'fake_desk.dart';
import 'handler_rig.dart';
import 'relay_rig.dart';
import 'subjects.dart';
import 'sync_rig.dart';
import 'twin.dart';

String _id(int number) => number.toRadixString(16).padLeft(12, '0');

String _sql() => one([
  'SELECT right', 'SELECT a', 'SELECT a', 'select long', 'SELECT b right', //
  if (rarely(3)) ...['SELECT empty', 'SELECT fails', 'no docker'],
]);

/// Serves each kind of question: it has the fields of all.
Json _reply() {
  final sql = _sql();
  return {
    'question': one([
      ' Which rule decides it? 🐢?', 'Which column has a gap? ', '', //
      'Would ROUND help?', 'Does Coalesce( help?', 'Is it select a from b?',
      'Which table? Which row?', 'In which format is it?', '${'ż' * 400}?',
      'What does GROUP BY do?', 'No question',
    ]),
    'title': one(['Żółw', 'A sum', ' ']),
    'topic': 'joins',
    'task_md': one(['Count them.', 'Sum them. 🐢']),
    'schema_sql': 'CREATE TABLE a (b INT);',
    'reference_sql': one(['SELECT 1;', 'refuse', if (rarely(4)) 'no docker']),
    'verdict': one([
      'correct', 'correct', 'correct', 'correct', 'wrong_prediction', //
      'wrong_reasoning', 'partial', 'start', if (rarely(4)) 'maybe',
    ]),
    'feedback_md': one([
      '', 'Yes. ', 'Look at the table.', 'Try ROUND or CAST.', //
      'It gives a | 1', 'Use HAVING (and count(x)).',
    ]),
    'mastered': !rarely(3),
    'summary_md': one([' |a|b| ', '|rule|', if (rarely(3)) '']),
    'question_md': one([
      '```sql\n$sql\n```\nWhich rows, and why?', //
      '```sql\n$sql\n```\nWhich rows, and why?',
      'As in the earlier query: why?', 'Rewrite it:\nselect   A',
      'It gives a,1. Why?', 'What would COUNT give?', '',
    ]),
    'query': sql,
  };
}

final List<String> _drills = [
  for (final meta in SqlDrills(environment: const {'HOME': '/none'}).list())
    meta.id,
];

(String, Json) _drill() {
  final id = rarely() ? 'nothing' : one(_drills);
  return switch (chance.nextInt(10)) {
    0 => ('sql_list', {}),
    < 3 => ('sql_get', {'id': id}),
    < 5 => ('sql_run', {'id': id, 'sql': _sql()}),
    < 6 => (
      'sql_predict',
      {
        'id': one([..._drills.where((id) => id.startsWith('t')), 'nothing']),
        'grid': one([
          [
            ['1', 'a'],
          ],
          [
            ['ERROR'],
          ],
          <Object?>[],
        ]),
      },
    ),
    < 9 => (
      'sql_hint',
      {
        'id': id,
        if (!rarely(3)) 'sql': one(['', 'SELECT żółw']),
        if (rarely(2))
          'last_result': {
            'ok': true,
            'rows': [
              ['ż', '1'],
            ],
            'error': 'żółw',
          },
        'history': [for (var at = chance.nextInt(4); at > 0; at--) 'Why $at?'],
      },
    ),
    _ => (
      'sql_generate',
      {
        'topic': one([...sqlLessonPlan.keys]),
        if (rarely(2)) 'difficulty': 'hard',
      },
    ),
  };
}

List<(String, Json)> _lesson(int number, String topic) => [
  ('sql_lesson_turn', {'topic': topic}),
  for (var at = 0; at < 9; at++)
    (
      'sql_lesson_turn',
      {
        'topic': rarely(20) ? 'window' : topic,
        'lesson_id': _id(rarely(20) ? 99 : number),
        if (!rarely(6))
          'answer': one(['None, as round(x) is NULL', 'All 🐢', 'a and 1']),
      },
    ),
];

/// The subject that gets the cards, and the pages that they quote.
Map<String, String> _files(Directory data) {
  final pages = <String, List<String>>{};
  for (final card in sqlBank.values.expand((cards) => cards)) {
    (pages[card.source] ??= []).add(card.excerpt);
  }
  return {
    for (final MapEntry(:key, :value) in pages.entries)
      'sources/${'${sha256.convert(utf8.encode(key))}'.substring(0, 24)}':
          rarely(6) ? 'Another text.' : value.join('\n'),
    for (final name in ['meta', 'plan', 'cards'])
      'data/subjects/$sqlSubject/$name.json': File(
        '${data.path}/subjects/${pickSubjects.first}/$name.json',
      ).readAsStringSync(),
  };
}

final RegExp _eventId = RegExp(r'(eid\\": \\"\w{10})\w{16}');

Future<List<Object?>> _play(List<(String, Json)> requests) async {
  final rig = await RelayRig.open();
  changeFiles(rig.home, _files(rig.lesson.root));
  final replies = [for (var at = 0; at < 40; at++) _reply()];
  final asked = File('${rig.home.path}/asked.txt');
  void note(Object? line) =>
      asked.writeAsStringSync('${pythonJsonEncode(line)}\n', mode: .append);
  var (answered, made) = (0, 0);
  rig.lesson.model = (rules, ask, form) async {
    note([rules, ask, form]);
    return jsonDecode(jsonEncode(replies[answered++ % replies.length])) as Json;
  };
  final projects = FocusProjects(
    directory: Directory('${rig.home.path}/focus'),
    keyFile: File('${rig.home.path}/no_key'),
    leetcodeLedger: File('${rig.home.path}/no_ledger'),
    trackerEnv: File('${rig.home.path}/no_tracker'),
    clock: () => DateTime.fromMillisecondsSinceEpoch(rig.ms),
    log: (line) => rig.log('WARNING', line),
  );
  final desk = FakeDesk(
    SqlDrills(environment: {'SQL_DRILLS_DATA': '${rig.home.path}/drills'}),
    note,
  );
  return await HandlerTwin(
    rig,
    fakes: 'sql_fakes_twin',
    env: const {
      'SQL_DRILLS_DATA': '~~/drills',
      'FOCUS_PROJECT_DATA': '~~/focus',
      'FOCUS_PROJECT_KEY': '~~/no_key',
      'FOCUS_PROJECT_LEETCODE_LEDGER': '~~/no_ledger',
      'KUHYTRACK_ENV': '~~/no_tracker',
    },
    more: {'replies': replies},
  ).check(
    {
      ...SqlHandlers(desk, projects).byKind,
      ...SqlCoachHandlers(desk).byKind,
      ...SqlLessonHandler(desk, projects, newId: () => _id(++made)).byKind,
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
  final seen = <String, int>{};
  void count(String what) => seen[what] = (seen[what] ?? 0) + 1;

  test('the cards and the drills by hand are the same', () async {
    final mine = [
      {
        for (final MapEntry(:key, :value) in sqlBank.entries)
          key: [
            for (final card in value)
              {
                'key': card.key,
                'front': card.front,
                'rule': card.rule,
                'source': card.source,
                'excerpt': card.excerpt,
                'schema': card.schema,
                'query': card.query,
              },
          ],
      },
      [for (final spec in drillPack) spec.id.substring(spec.id.length - 8)],
    ];
    final python = await askPython('sql_bank_twin.py', null);
    expect(differenceOf(mine, python), isNull);
  });

  test('the drills and the hints are those of Python', () async {
    for (var run = 0; run < 8; run++) {
      final said = await _play([for (var at = 0; at < 40; at++) _drill()]);
      for (final answer in said) {
        switch (answer) {
          case {'truncated': true}:
            count('cut');
          case {'question': _}:
            count('hint');
          case {'title': _}:
            count('made');
          case ['refused', final String code, _, _]:
            count(code);
        }
      }
    }
    expect(seen.keys, hasLength(6), reason: '$seen');
  });

  test('a guided lesson goes as in Python', () async {
    seen.clear();
    for (var run = 0; run < 12; run++) {
      final topics = [...sqlLessonPlan.keys]..shuffle(chance);
      for (final answer in await _play([
        for (final (at, topic) in topics.take(4).indexed)
          ..._lesson(at + 1, topic),
      ])) {
        if (answer case final Json shown) {
          for (final key in ['done', 'summary_md', 'thread', 'result']) {
            if (shown.containsKey(key)) count(key);
          }
        }
        if (answer case ['refused', _, final String why, _]) {
          count(why.split(' ').first);
        }
      }
    }
    expect(seen['done'], greaterThan(0), reason: '$seen');
    expect(seen.keys, hasLength(greaterThan(7)), reason: '$seen');
  });
}
