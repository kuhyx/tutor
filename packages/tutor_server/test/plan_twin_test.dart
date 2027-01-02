/// The plan of the day and the phone check are those of Python.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:focus_project/focus_project.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/relay/focus_handlers.dart';
import 'package:tutor_server/src/relay/phone_report.dart';
import 'package:tutor_server/src/relay/plan_handlers.dart';
import 'package:tutor_server/src/store.dart';

import 'handler_rig.dart';
import 'relay_rig.dart';
import 'subjects.dart';
import 'sync_rig.dart';

const double _begin = 1791000000;
const List<List<Object?>> _noWrites = [];
const List<String> _targets = [
  ...pickSubjects,
  'two-sum',
  'joins',
  'review',
  'Not An Id',
];

/// A time of today, or of another day.
int _time() =>
    ((_begin + one([-90000, -7200, -700, -500, 3600, 90000])) * 1000).round();

/// What the lessons left, and the plan of today.
Map<String, String> _files(String day) {
  final ids = [for (var at = 0; at < 9; at++) 's$at'];
  return {
    for (var at = 0; at < 4; at++) ...{
      'lc_sessions/$at.json': jsonEncode({
        'slug': 'two-sum',
        'exit_ms': rarely(3) ? null : _time(),
      }),
      'sql_lessons/$at.json': rarely(6)
          ? '{broken'
          : jsonEncode({'topic': 'joins', 'mastered_ms': _time()}),
      'mocks/$at.json': jsonEncode(
        rarely(3)
            ? {'result': null}
            : {
                'result': {'finished_ms': _time()},
              },
      ),
    },
    if (!rarely(9))
      'plan/$day.json': rarely(9)
          ? '[1]'
          : jsonEncode({
              'note': 'żółw',
              if (!rarely(3))
                'done': [
                  for (final id in ids)
                    if (rarely(5)) id,
                  if (rarely(3)) 7,
                ],
              'steps': [
                for (final id in ids)
                  {
                    'id': rarely(12) ? 5 : id,
                    'title': 'Step $id',
                    'kind': one([
                      'coach', 'sql_lesson', 'sql_drill', 'cards', 'cards', //
                      'cards', 'mock', 'note', 'other',
                    ]),
                    'target': one(_targets),
                  },
              ],
            }),
  };
}

void main() {
  test('each plan is that of Python', () async {
    final seen = {'ticked': 0, 'open': 0, 'refused': 0};
    for (var run = 0; run < 12; run++) {
      final rig = await RelayRig.open();
      changeFiles(rig.lesson.root, _files(localDay(_begin).day));
      final said = await HandlerTwin(rig).check(planHandlers, [
        for (var at = 0; at < 6; at++)
          if (rarely(2))
            (
              now: _begin + 300 * at,
              kind: 'plan_today',
              body: const {},
              writes: _noWrites,
            )
          else
            (
              now: _begin + 300 * at,
              kind: 'plan_step_done',
              body: {'id': 's${chance.nextInt(11)}'},
              writes: _noWrites,
            ),
      ]);
      for (final answer in said.take(6)) {
        if (answer is! Json) {
          seen['refused'] = seen['refused']! + 1;
          continue;
        }
        for (final step in (answer['steps']! as List<Object?>).cast<Json>()) {
          final key = step['done']! as bool ? 'ticked' : 'open';
          seen[key] = seen[key]! + 1;
        }
      }
    }
    expect(seen.values, everyElement(greaterThan(5)), reason: '$seen');
  });

  test('each report about the phone is that of Python', () async {
    var reports = 0;
    for (var run = 0; run < 8; run++) {
      final rig = await RelayRig.open();
      final first = Day.of(
        DateTime.fromMillisecondsSinceEpoch(_begin.round() * 1000),
      );
      for (var day = 0; day < 4; day++) {
        if (rarely(2)) {
          changeFiles(rig.lesson.root, _files('${first + day}'));
        }
      }
      final projects = FocusProjects(
        directory: Directory('${rig.home.path}/focus'),
        keyFile: File('${rig.home.path}/no_key'),
        leetcodeLedger: File('${rig.home.path}/no_ledger'),
        trackerEnv: File('${rig.home.path}/no_tracker'),
        clock: () => DateTime.fromMillisecondsSinceEpoch(rig.ms),
        log: (line) => rig.log('WARNING', line),
      );
      final check = PhoneReport(rig.parts, projects);
      var now = _begin;
      await HandlerTwin(
        rig,
        fakes: 'phone_check_twin',
        env: const {
          'FOCUS_PROJECT_DATA': '~~/focus',
          'FOCUS_PROJECT_KEY': '~~/no_key',
          'FOCUS_PROJECT_LEETCODE_LEDGER': '~~/no_ledger',
          'KUHYTRACK_ENV': '~~/no_tracker',
        },
      ).check(
        {
          ...FocusHandlers(projects).byKind,
          'focus_status': (_) async {
            await check.tick();
            return {};
          },
        },
        [
          (
            now: now,
            kind: 'focus_create',
            body: {
              'name': 'Mock test',
              'start': '$first',
              'end': '${first + 18}',
              'replaces': ['reading'],
              'daily_minutes': 240,
              'unlock_minutes': 30,
              'subjects': [if (!rarely(5)) 'algebra', 'żuk', 'gone'],
              if (!rarely(5)) ...{
                'kind': 'interview',
                'test_at': '${first + 18}T10:30',
                'trips': [
                  {'start': '${first + 2}', 'end': '${first + 4}'},
                ],
              },
            },
            writes: _noWrites,
          ),
          for (var at = 0; at < 30; at++)
            (
              now: now += one([60, 300, 1700, 1900, 30000]),
              kind: 'focus_status',
              body: const <String, Object?>{},
              writes: [
                if (rarely(4))
                  [
                    'presence/clients/phone${chance.nextInt(2)}',
                    {
                      'platform': one(['android', 'android', 'web']),
                      'seen': (now * 1000).round() - one([0, 50000, 86000000]),
                    },
                  ],
              ],
            ),
        ],
      );
      for (final MapEntry(:key, :value) in filesIn(rig.home).entries) {
        if (key.startsWith('focus/')) {
          reports += 'phone_check'.allMatches(value).length;
        }
      }
    }
    expect(reports, greaterThan(20));
  });
}
