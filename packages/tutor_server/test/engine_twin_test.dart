/// Whole lessons go as in Python: what the page shows, what the model is asked
/// and what is written.
@TestOn('linux')
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/backend_mode.dart';

import 'difference.dart';
import 'lesson_fakes.dart';
import 'quiz_files.dart';
import 'random_lesson.dart';
import 'subjects.dart';
import 'twin.dart';

/// Python has no code for some refusals.
Object? _refusal(Object? said) => switch (said) {
  [['refused', _, final why], final asked] => [
    ['failed', why],
    asked,
  ],
  _ => said,
};

void main() {
  late Directory home;
  setUp(() => home = Directory.systemTemp.createTempSync('tutor_engine'));
  tearDown(() => home.deleteSync(recursive: true));

  test('lessons go as in Python', () async {
    final key = File('${home.path}/key')..writeAsStringSync('secret');
    final phase = writePhase(File('${home.path}/phase'));
    final many = int.parse(Platform.environment['TWIN_LESSONS'] ?? '12');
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
      final lesson = RandomLesson(root, key, phase, isFree: at % 5 == 4);
      lessons.add(lesson);
      mine.add(
        await onBackend(() async {
          return [for (var step = 0; step < 40; step++) await lesson.step()];
        }, isFree: lesson.isFree),
      );
    }
    final theirs =
        (await askPython('engine_twin.py', {
              'key': key.path,
              'phase': phase.path,
              'pages': lessonPages,
              'lessons': [
                for (final (at, lesson) in lessons.indexed)
                  {
                    'root': pythons[at].path,
                    'free': lesson.isFree,
                    'replies': lesson.replies,
                    'steps': lesson.steps,
                  },
              ],
            }))!
            as List<Object?>;
    final ends = <String, int>{};
    for (final (at, lesson) in lessons.indexed) {
      final python = (theirs[at]! as List<Object?>).cast<List<Object?>>();
      for (final (which, said) in mine[at].indexed) {
        final other = python[which];
        final isCoded =
            other.first is List && (other.first! as List).first == 'refused';
        expect(
          differenceOf(isCoded ? said : _refusal(said), other),
          isNull,
          reason: 'lesson $at, step $which: ${lesson.steps[which]}',
        );
        final isRefused = switch (said) {
          [['refused' || 'failed', ...], _] => true,
          _ => false,
        };
        if (!isRefused) {
          ends.update(
            '${lesson.steps[which]['op']}',
            (n) => n + 1,
            ifAbsent: () => 1,
          );
        }
      }
      expect(
        differenceOf(quizFiles(lesson.root), quizFiles(pythons[at])),
        isNull,
        reason: 'the files of lesson $at',
      );
    }
    // Twelve lessons can miss a kind of step by chance.
    if (many >= 40) expect(ends, hasLength(14), reason: '$ends');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
