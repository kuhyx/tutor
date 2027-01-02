/// Runs of the card drawer print and write the same as `draw-cards` in Python.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/draw_cards.dart';
import 'package:tutor_server/src/idle_wait.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';

import 'fake_curriculum.dart';
import 'subjects.dart';
import 'twin.dart';

typedef _Run = ({
  List<String> argv,
  DrawOptions options,
  bool isChanged,
  String fail,
});

_Run _run(
  String argv,
  DrawOptions options, {
  bool isChanged = false,
  String fail = '',
}) => (
  argv: [
    for (final word in argv.split(' '))
      if (word.isNotEmpty) word,
  ],
  options: options,
  isChanged: isChanged,
  fail: fail,
);

final List<_Run> _runs = [
  _run('--dry-run', const DrawOptions(isDry: true)),
  _run('--limit 7 --jobs 1', const DrawOptions(limit: 7, jobs: 1)),
  _run(
    '--new --jobs 1 --limit 4',
    const DrawOptions(onlyNew: true, jobs: 1, limit: 4),
  ),
  _run('--subject zoo', const DrawOptions(subject: 'zoo')),
  _run(
    '--subject algebra --jobs 1 --redo',
    const DrawOptions(subject: 'algebra', jobs: 1, withDrawn: true),
    isChanged: true,
  ),
  _run(
    '--ids c0-1,c1-1 --jobs 1',
    const DrawOptions(ids: {'c0-1', 'c1-1'}, jobs: 1),
  ),
  for (final fail in ['one', 'one'])
    _run(
      '--redo --jobs 1',
      const DrawOptions(withDrawn: true, jobs: 1),
      fail: fail,
    ),
  for (var n = 0; n < 12; n++) _run('--jobs 1', const DrawOptions(jobs: 1)),
  _run('--new --jobs 1', const DrawOptions(onlyNew: true, jobs: 1)),
  _run('--dry-run --redo', const DrawOptions(isDry: true, withDrawn: true)),
];

void main() {
  late Directory home;
  setUp(() {
    home = Directory.systemTemp.createTempSync('tutor_draw');
    addTearDown(() => home.deleteSync(recursive: true));
  });

  test('the runs are those of Python', () async {
    final key = File('${home.path}/key')..writeAsStringSync('secret');
    final python = Directory('${home.path}/python')..createSync();
    final dart = Directory('${home.path}/dart')..createSync();
    inventSubjects(python, [
      'algebra', firstSubject, 'gone', //
      for (var n = 0; n < 5; n++) 'more-$n',
    ]);
    File('${python.path}/log.jsonl').writeAsStringSync(
      '${jsonEncode({
        'dev': 'pc', 'eid': '01KZZZZZZZZZZZZZZZZZZZZZZZ', //
        'k': 'subject_archive', 'at': firstTime, 's': 'gone',
      })}\n',
      mode: FileMode.append,
    );
    File('${python.path}/progress.json')
        .writeAsStringSync('{"cards_done": {"c0-1": {}, "c2-1": {}}}');
    copySubjects(python, dart);
    File('${python.path}/progress.json').copySync('${dart.path}/progress.json');
    final twin =
        (await askPython('draw_twin.py', {
              'root': python.path,
              'key': key.path,
              'runs': [
                for (final run in _runs)
                  {'argv': run.argv, 'change': run.isChanged, 'fail': run.fail},
              ],
            }))!
            as Json;
    final calls = [...(twin['calls']! as List<Object?>).cast<List<Object?>>()];
    Future<Json> model(String rules, String prompt, Json form) async {
      final call = calls.removeAt(0);
      expect(prompt, call[1]);
      expect(rules, call[0]);
      expect(form, call[2]);
      if (call[4] case final String code) {
        throw RequestError(
          RequestCode.values.firstWhere((one) => one.word == code),
          'no luck',
        );
      }
      return jsonDecode(jsonEncode(call[3])) as Json;
    }

    final all = fakeCurriculum(dart, key: key, model: model);
    for (final (at, run) in _runs.indexed) {
      final said = StringBuffer();
      var code = 2;
      try {
        code = await CardDrawer(
          all,
          say: said.writeln,
          wait: (all) async {
            if (!run.isChanged) return;
            final cards = all.subjects.cards('algebra');
            cards['c0-1']!.rev++;
            final meta = all.subjects.needMeta('algebra');
            all.subjects.commit('algebra', meta, Change(cards: cards));
          },
        ).run(run.options);
      } on RequestError catch (error) {
        said.writeln('stopped: ${error.message}');
      }
      final [Object? rc, Object? text] =
          (twin['out']! as List<Object?>)[at]! as List<Object?>;
      expect(
        '$said'.replaceAll(dart.path, 'ROOT'),
        '$text'.replaceAll(python.path, 'ROOT'),
        reason: 'run $at: ${run.argv}',
      );
      expect(code, rc, reason: 'run $at: ${run.argv}');
    }
    expect(calls, isEmpty);
    expect(filesOf(dart), filesOf(python));
  });

  test('batches side by side are told in their order', () async {
    final root = Directory('${home.path}/data')..createSync();
    final key = File('${home.path}/key')..writeAsStringSync('secret');
    inventSubjects(root, ['a', 'b', 'c', 'd', 'e']);
    var (running, most, asked) = (0, 0, 0);
    Future<Json> model(String rules, String prompt, Json form) async {
      final turn = asked++;
      most = ++running > most ? running : most;
      await Future<void>.delayed(Duration(milliseconds: 40 - 10 * (turn % 4)));
      running--;
      return {'cards': <Object?>[]};
    }

    final all = fakeCurriculum(root, key: key, model: model);
    final said = <String>[];
    final drawer = CardDrawer(all, say: said.add, wait: (_) async {});
    final subjects = [for (final batch in drawer.batches()) batch.subject];
    expect(await drawer.run(const DrawOptions()), 1);
    expect(most, 3);
    expect([
      for (final line in said)
        if (line.contains(' drawn, ')) line.split(':').first,
    ], subjects);
  });

  // Not in the comparison: Python may begin one more call before it stops.
  test('an outage stops the run, and the next one goes on', () async {
    final root = Directory('${home.path}/data')..createSync();
    final key = File('${home.path}/key')..writeAsStringSync('secret');
    inventSubjects(root, ['a', 'b', 'c']);
    var asked = 0;
    Future<Json> model(String rules, String prompt, Json form) async {
      if (++asked == 3) {
        throw const RequestError(.claudeUnavailable, 'no luck');
      }
      return {'cards': <Object?>[]};
    }

    final all = fakeCurriculum(root, key: key, model: model);
    final said = <String>[];
    final drawer = CardDrawer(all, say: said.add, wait: (_) async {});
    const options = DrawOptions(jobs: 1);
    await expectLater(drawer.run(options), throwsA(isA<RequestError>()));
    expect(asked, 3);
    expect(said.where((line) => line.contains(' drawn, ')), hasLength(1));
    expect(await drawer.run(options), 1); // the lock is free again
  });

  test('who writes a reply is waited for', () {
    final sessions = Directory('${home.path}/sessions');
    bool isBusy([Duration later = Duration.zero]) =>
        isReplying(sessions, DateTime.now().add(later), warn: printOnFailure);
    expect(isBusy(), isFalse);
    sessions.createSync();
    expect(isBusy(), isFalse);
    final log = File('${sessions.path}/b.jsonl')
      ..writeAsStringSync('{"type": "tutor"}\n{"type": "learner"}\n');
    File('${sessions.path}/a.jsonl').writeAsStringSync('{"type": "tutor"}\n');
    expect(isBusy(), isTrue);
    expect(isBusy(const Duration(minutes: 16)), isFalse);
    for (final text in ['{"type": "tutor"}\n', '', '[1]', '{"type": "lear']) {
      log.writeAsStringSync(text);
      expect(isBusy(), isFalse, reason: text);
    }
  });
}
