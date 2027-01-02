/// The requests of the chat give the same as in Python, and leave the lesson
/// the same.
@TestOn('linux')
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/store.dart';

import 'chat_rig.dart';
import 'difference.dart';
import 'lesson_fakes.dart';
import 'random_lesson.dart';
import 'relay_rig.dart';
import 'subjects.dart';
import 'twin.dart';

/// The request of the page for [step]; null for what it cannot ask.
Json? _asRequest(Json step, String live, int ms) {
  final subject = step['subject'];
  final device = step['device'];
  final session = rarely(6) || live.isEmpty ? '20260101-000000-0000' : live;
  final (kind, body) = switch (step['op']) {
    'start' => (
      'session_start',
      {
        'subject': subject,
        'card': step['card'],
        'struggle': step['struggling'],
        'resume': rarely(2),
      },
    ),
    'continue' => ('session_start', {'subject': subject, 'resume': true}),
    'module' => (
      'session_start',
      {'subject': subject, 'module': step['module']},
    ),
    'reply' => ('message', {'session': session, 'text': step['text']}),
    'next' => ('next', {'session': session}),
    'stop' => ('stop', {'session': session}),
    'done' => (
      'card_done',
      {'subject': subject, 'card': step['card'], 'done': step['done']},
    ),
    'resume' => ('session_resume', {'session': step['session']}),
    'follow' => ('follow_up_open', {'session': step['session']}),
    _ => ('', const <String, Object?>{}),
  };
  if (kind.isEmpty) return null;
  return {
    'kind': kind,
    'dev': rigPhone,
    'created': ms,
    'sent_at': ?(rarely(4) ? ms - 12000 : null),
    'body': {
      for (final MapEntry(:key, :value) in body.entries) key: ?value,
      if (const {
        'session_start',
        'session_resume',
        'message',
        'next',
      }.contains(kind))
        'device': device,
    },
  };
}

void main() {
  late Directory home;
  setUp(() => home = Directory.systemTemp.createTempSync('tutor_chat'));
  tearDown(() => home.deleteSync(recursive: true));

  test('the requests go as in Python', () async {
    final key = File('${home.path}/key')..writeAsStringSync('secret');
    final phase = writePhase(File('${home.path}/phase'));
    final many = int.parse(Platform.environment['TWIN_LESSONS'] ?? '10');
    final lessons = <RandomLesson>[];
    final pythons = <Directory>[];
    final mine = <List<Object?>>[];
    final kinds = <String>{};
    for (var at = 0; at < many; at++) {
      final python = Directory('${home.path}/p$at/data')
        ..createSync(recursive: true);
      final root = Directory('${home.path}/d$at/data')
        ..createSync(recursive: true);
      inventSubjects(python);
      addFresh(python);
      copySubjects(python, root);
      pythons.add(python);
      late final ChatRig rig;
      final lesson = RandomLesson(
        root,
        key,
        phase,
        isFree: false,
        serve: (step) {
          final live = rig.lesson.engine.live?.talk.sessionId ?? '';
          final ms = (rig.lesson.now * 1000).round();
          final request = _asRequest(step, live, ms);
          if (request == null) return null;
          final pick = one([...pickSubjects, 'fresh', null, 7, 'No Slug']);
          final id = requestId(rig.lesson.steps.length % 100);
          step.addAll({'request': request, 'rid': id, 'pick': pick});
          return rig.serve(request, id: id, pick: pick).then((result) {
            kinds.add(request['kind']! as String);
            return [result, rig.lesson.engine.state()];
          });
        },
      );
      rig = ChatRig(lesson);
      lessons.add(lesson);
      mine.add([for (var step = 0; step < 40; step++) await lesson.step()]);
    }
    expect(kinds, hasLength(7), reason: 'some kinds were always refused');
    final answer = await askPython('chat_twin.py', {
      'key': key.path,
      'phase': phase.path,
      'pages': lessonPages,
      'lessons': [
        for (final (at, lesson) in lessons.indexed)
          {
            'root': pythons[at].path,
            'free': false,
            'replies': lesson.replies,
            'steps': lesson.steps,
          },
      ],
    });
    final theirs = answer! as List<Object?>;
    for (final (at, lesson) in lessons.indexed) {
      final python = theirs[at]! as List<Object?>;
      for (final (which, said) in mine[at].indexed) {
        expect(
          differenceOf(withoutCode(said), withoutCode(python[which])),
          isNull,
          reason: 'lesson $at, step $which: ${lesson.steps[which]}',
        );
      }
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}

/// What was said, but a refusal without its code: Python has no code for some.
Object? withoutCode(Object? said) => switch (said) {
  [['refused', _, final why], final asked] => [
    ['failed', why],
    asked,
  ],
  _ => said,
};
