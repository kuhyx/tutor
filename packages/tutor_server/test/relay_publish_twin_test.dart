/// What the relay writes for the app after each step of a lesson is the same
/// as in Python.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/guard_route.dart';
import 'package:tutor_server/src/leetcode_bar.dart';
import 'package:tutor_server/src/relay/done_map.dart';
import 'package:tutor_server/src/relay/publisher.dart';
import 'package:tutor_server/src/relay/tree.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/unit_credit.dart';

import 'difference.dart';
import 'lesson_fakes.dart';
import 'random_lesson.dart';
import 'subjects.dart';
import 'twin.dart';

/// The database: it notes each write, and has only the nodes of the step.
class _Recorder implements Tree {
  List<Object?> calls = [];
  Json nodes = const {};

  @override
  Future<Object?> get(
    String path, {
    Map<String, String> query = const {},
  }) async => nodes[path];

  @override
  Future<Object?> put(String path, Object? value) async {
    calls.add(jsonDecode(jsonEncode(['put', path, value])));
    return value;
  }

  @override
  Future<void> patch(String path, Json values) async =>
      calls.add(jsonDecode(jsonEncode(['patch', path, values])));

  @override
  Object? noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

/// Says what the step has for it.
class _Guard implements GuardRoute {
  Json? said;

  @override
  Future<Json?> theory() async => said;

  @override
  Object? noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

/// What the guard may say on [day].
Json? _inventGuard(String day) => rarely(4)
    ? null
    : {
        'checked': !rarely(),
        'phase': rarely() ? 'solve' : 'theory',
        'day': rarely() ? '2026-10-02' : day,
        'unit': one(['m0', 'm0', 'm0', null, 'm1', 4]),
        'minutes_per_credit': one<Object?>([30, 30, 30, 0, '30', true, null]),
        'minutes_into_credit': one<Object?>([0, 12, 29, 31, 12.5, -1]),
        'credits_today': one<Object?>([0, 2, 10001, null]),
        'needed': one<Object?>([3, 5, false]),
      };

Json _inventNodes(Directory root) {
  final sessions = Directory('${root.path}/sessions');
  return {
    if (!rarely(4)) 'rev/stats': one<Object?>([3, 'junk']),
    'session_index': rarely()
        ? 'junk'
        : {
            if (sessions.existsSync())
              for (final file in sessions.listSync())
                if (!rarely(4))
                  file.uri.pathSegments.last.replaceFirst('.jsonl', ''): one([
                    {'rev': 1},
                    {'rev': 1000},
                    {'rev': 'x'},
                    'junk',
                  ]),
          },
  };
}

/// All steps of [lesson], and what was published after each.
Future<List<Object?>> _publish(RandomLesson lesson, Directory drawings) async {
  final guard = _Guard();
  final tree = _Recorder();
  final done = DoneMap(
    File('${lesson.root.path}/done.jsonl'),
    0,
    log: (_, _) {},
  );
  final made = <List<Object?>>[];
  Publisher? publisher;
  for (var at = 0; at < 40; at++) {
    final before = lesson.engine;
    await lesson.step();
    final step = lesson.steps.last;
    final engine = lesson.engine;
    if (publisher == null || !identical(engine, before)) {
      publisher = Publisher(
        tree,
        engine,
        done,
        bar: LeetcodeBar(engine.all, UnitCredit(lesson.ledger), guard),
        pictureUrl: (page) async => '$page?w',
        diagrams: drawings,
        elapsed: () => Duration(milliseconds: (lesson.now * 1000).round()),
      );
    }
    final publish = one([
      'after', 'refresh', 'refresh', 'stats', 'startup', //
      if (rarely(3)) 'force',
    ]);
    step.addAll({
      'guard': guard.said = _inventGuard(localDay(engine.clock.time).day),
      'nodes': tree.nodes = _inventNodes(lesson.root),
      'publish': publish,
    });
    tree.calls = [];
    if (step['op'] == 'reply' && step['id'] != 'same') {
      done.add(
        step['id']! as String,
        at: lesson.now,
        device: 'phone',
        kind: 'turn',
        result: {},
      );
    }
    switch (publish) {
      case 'startup':
        tree.calls.add(await publisher.startup());
      case 'force':
        tree.calls.add(await publisher.startup(isForced: true));
      case 'after':
        await publisher.after({engine.live?.talk.sessionId ?? '', '', 'x'});
      case 'stats':
        await publisher.stats();
      default:
        await publisher.refresh();
    }
    made.add(tree.calls);
  }
  return made;
}

void main() {
  test('the relay publishes as Python does', () async {
    final home = Directory.systemTemp.createTempSync('tutor_publish');
    addTearDown(() => home.deleteSync(recursive: true));
    final key = File('${home.path}/key')..writeAsStringSync('secret');
    final phase = writePhase(File('${home.path}/phase'));
    final drawings = Directory('${home.path}/drawings')..createSync();
    final many = int.parse(Platform.environment['TWIN_LESSONS'] ?? '8');
    final lessons = <RandomLesson>[];
    final pythons = <Directory>[];
    final mine = <List<Object?>>[];
    for (var at = 0; at < many; at++) {
      final python = Directory('${home.path}/p$at/data')
        ..createSync(recursive: true);
      final root = Directory('${home.path}/d$at/data')
        ..createSync(recursive: true);
      inventSubjects(python);
      addFresh(python);
      copySubjects(python, root);
      pythons.add(python);
      final lesson = RandomLesson(
        root,
        key,
        phase,
        isFree: false,
        favourite: gatedSubject,
      );
      lessons.add(lesson);
      mine.add(await _publish(lesson, drawings));
    }
    final theirs =
        (await askPython('relay_publish_twin.py', {
              'key': key.path,
              'phase': phase.path,
              'pages': lessonPages,
              'lessons': [
                for (final (at, lesson) in lessons.indexed)
                  {
                    'root': pythons[at].path,
                    'drawings': drawings.path,
                    'free': false,
                    'replies': lesson.replies,
                    'steps': lesson.steps,
                  },
              ],
            }))!
            as List<Object?>;
    var bars = 0;
    for (final (at, lesson) in lessons.indexed) {
      final python = theirs[at]! as List<Object?>;
      for (final (which, calls) in mine[at].indexed) {
        expect(
          differenceOf(calls, python[which]),
          isNull,
          reason: 'lesson $at, step $which: ${lesson.steps[which]}',
        );
        if (jsonEncode(calls).contains('"per_credit"')) bars++;
      }
    }
    expect(bars, isPositive, reason: 'no bar was shown');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
