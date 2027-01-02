/// A phone's nodes are taken in, paid and answered as in Python.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:rtdb_relay_dart/rtdb_relay_testing.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/feedback_log.dart';
import 'package:tutor_server/src/relay/phone_intake.dart';
import 'package:tutor_server/src/store.dart';

import 'difference.dart';
import 'relay_rig.dart';
import 'subjects.dart';
import 'sync_rig.dart';
import 'twin.dart';

const double _begin = 1791000000;
const _ids = [
  '20261003-041000-cd01', '20261003-043000-cd02', '20261003-050000-cd03', //
];

/// A session from [from]: each answer comes some time after the question.
List<Json> _talk(double from) {
  var at = from;
  final turn = {'message': 'Look.', 'questions': <Object?>[]};
  Json line(String type, [Json more = const {}]) => {
    'type': type, 't': at, 'mono': at, 'boot': 'b1', ...more, //
  };
  return [
    line('start', {'card': 'c0-1', 'subject': one(pickSubjects)}),
    line('tutor', {'turn': turn}),
    for (var many = 2 + chance.nextInt(8); many > 0; many--) ...[
      () {
        at += one([40, 90, 200, 500]);
        return line('learner', {'text': 'It is 5', 'msg_id': 'm$many'});
      }(),
      if (rarely(9)) line('credit', {'recorded': false}),
      if (rarely(12)) line('unheard'),
      line('tutor', {'turn': turn}),
    ],
    if (!rarely(3)) line(one(['stop', 'handover'])),
  ];
}

Json _set(String subject) => {
  'new': rarely(2),
  'meta': {'title': 'Mine', 'goal': 'To know', 'status': 'active'},
  'concepts': [
    {'name': 'n${chance.nextInt(9)}'},
  ],
  if (rarely(3))
    'cards': {
      'c0-1': {'base': 'old', 'card': null},
    },
};

String _linePath(String session, int number) =>
    'phone/$rigPhone/sessions/$session/l${'$number'.padLeft(5, '0')}';

/// Rounds of the take-in, with what the phone wrote before each.
List<Json> _steps() {
  final talks = [
    for (final (at, id) in _ids.indexed) (id, _talk(_begin + 1200 * at)),
  ];
  final sent = {for (final id in _ids) id: 0};
  return [
    for (var round = 0; round < 9; round++)
      {
        'now': _begin + 1500 + 900 * round,
        'resume': rarely(4) ? one(_ids) : null,
        'writes': [
          for (final (id, lines) in talks)
            if (rarely(2))
              for (var many = chance.nextInt(9); many > 0; many--)
                if (sent[id]! < lines.length)
                  [
                    _linePath(id, sent[id] = sent[id]! + 1),
                    lines[sent[id]! - 1],
                  ],
          if (rarely(2))
            () {
              final subject = one([...pickSubjects, 'of-the-phone']);
              return [
                'phone/$rigPhone/subjects/$subject/set$round',
                _set(subject),
              ];
            }(),
        ],
        'bare': [
          if (rarely(4))
            [
              'phone/$rigPhone/sessions/20261003-060000-ee01/l00001',
              {'type': 'start', 't': _begin, 'card': 'c0-1'},
            ],
          if (rarely(4)) ['phone/$rigPhone/taken/${one(_ids)}', 7],
          if (rarely(4)) ['phone/no-device', 'x'],
        ],
      },
  ];
}

void main() {
  test('each round is that of Python', () async {
    final seen = {'paid': 0, 'taken': 0, 'sets': 0};
    for (var run = 0; run < 8; run++) {
      final rig = await RelayRig.open();
      writeText(File('${rig.lesson.root.path}/log.jsonl'), '');
      if (rarely(2)) {
        writeText(
          File('${rig.lesson.root.path}/subjects/algebra/profile.json'),
          '{"background": "żółw", "rev": 1}',
        );
      }
      final theirs = Directory.systemTemp.createTempSync('tutor_intake');
      addTearDown(() => theirs.deleteSync(recursive: true));
      changeFiles(theirs, filesIn(rig.home));
      final live = await LiveRtdb.start();
      addTearDown(live.close);
      final steps = _steps();
      final reports = FeedbackLog(rig.lesson.root, now: DateTime.now);
      final intake = PhoneIntake(rig.parts, reports);
      final said = <Object?>[];
      for (final step in steps) {
        rig.lesson.now = step['now']! as double;
        for (final [path, value]
            in (step['writes']! as List<Object?>).cast<List<Object?>>()) {
          await rig.tree.put(path! as String, value);
        }
        for (final [path, value]
            in (step['bare']! as List<Object?>).cast<List<Object?>>()) {
          await rig.tree.client.raw().put('$treeRoot/$path', value);
        }
        if (step['resume'] case final String session) {
          await intake.beforeResume(session);
        } else {
          await intake.sync();
        }
        said.add(await rig.at('phone'));
      }
      final asked = {
        'key': '${theirs.path}/key',
        'phase': '${theirs.path}/phase',
        'pages': <String, String>{},
        'lessons': [
          {'root': '${theirs.path}/data', 'url': live.url, 'steps': steps},
        ],
      };
      final now = RegExp(r'\d{4}-\d\d-\d\d[T ]\d\d:\d\d:\d\d[^"\\]*');
      Object? plain(Object? said, String home) => jsonDecode(
        jsonEncode(said).replaceAll(home, '').replaceAll(now, 'now'),
      );
      Object? files(Directory home) => plain({
        for (final MapEntry(:key, :value) in filesIn(home).entries)
          if (key.startsWith('data/') && !key.endsWith('.lock')) key: value,
      }, home.path);
      final mine = plain([said, reports.read()], rig.home.path);
      final left = files(rig.home);
      await beside(() async {
        final answer = await askPython('phone_intake_twin.py', asked);
        final [python] = answer! as List<Object?>;
        expect(
          differenceOf(mine, plain(python, theirs.path)),
          isNull,
          reason: 'run $run',
        );
        expect(differenceOf(left, files(theirs)), isNull, reason: 'run $run');
      });
      final text = jsonEncode(left);
      seen['paid'] =
          seen['paid']! + RegExp(r'recorded\\*": true').allMatches(text).length;
      final last = jsonEncode(said.last);
      seen['taken'] = seen['taken']! + '"refused":'.allMatches(last).length;
      seen['sets'] = seen['sets']! + '"conflict":'.allMatches(last).length;
    }
    expect(seen.values, everyElement(greaterThan(5)), reason: '$seen');
  });
}
