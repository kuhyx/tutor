/// A subject cut into other modules is the same as in Python, or refused for
/// the same reason.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_reshaper.dart';
import 'package:tutor_server/src/subject_store.dart';

import 'fake_curriculum.dart';
import 'subjects.dart';
import 'twin.dart';

const _cases = 150;
const _page = 'https://example.org/p';
const _text = 'The oil cools the moving parts of the engine.';

typedef _Job = ({
  String subject,
  Directory python,
  Directory dart,
  Directory? copy,
  File shape,
  bool isDry,
});

Json _read(File file) => jsonDecode(file.readAsStringSync()) as Json;

/// Brings the plan of the subject in [folder] to rest, most times.
void _settle(Directory folder) {
  final file = File('${folder.path}/plan.json');
  final plan = _read(file);
  if (!rarely(30)) plan['status'] = 'approved';
  plan['notes'] = 'The old order';
  for (final raw in plan['modules']! as List<Object?>) {
    final module = raw! as Json
      ..remove('needs')
      ..remove('waiting');
    if (module['status'] == 'generating' && !rarely(60)) {
      module['status'] = 'locked';
    }
  }
  file.writeAsStringSync(jsonEncode(plan));
  if (rarely(2)) {
    File('${folder.path}/profile.json').writeAsStringSync(
      jsonEncode({'subject': 'old', 'card_style': 'Short.', 'max_cards': 9}),
    );
  }
  if (rarely(3)) {
    File('${folder.path}/paths.json').writeAsStringSync('{"c0-1": {"rev": 1}}');
  }
  if (rarely(3)) {
    File('${folder.path}/pinned.json').writeAsStringSync('{"m0": ["$_page"]}');
  }
}

/// A shape for [cards] (id to module); now and then a wrong one.
Object _shape(Map<String, String> cards) {
  if (rarely(50)) return one<Object>([<Object>[], <String, Object>{}]);
  final ids = [
    for (var at = 0; at < 4; at++)
      if (!rarely(4)) 'm$at',
    'n0',
    if (rarely(2)) 'n1',
    if (rarely(40)) 'n0',
  ]..shuffle(chance);
  final goes = {
    for (final MapEntry(key: id, value: module) in cards.entries)
      if (ids.contains(module) ? rarely(3) : !rarely(40)) id: one(ids),
    if (rarely(40)) 'c9-9': ids.first,
  };
  return {
    if (rarely(2)) 'notes': one(['', 'Why: żółw']),
    if (rarely(2)) 'profile': {'max_cards': 30, 'check_rule': 'Ask.'},
    'modules': [
      for (final (at, id) in ids.indexed)
        {
          'id': rarely(150) ? 'Bad id' : id,
          'title': 'The $id',
          if (rarely(2)) 'summary': 'About $id',
          'requires': [
            if (at > 0 && rarely(2)) one(ids.sublist(0, at)),
            if (rarely(150)) ids.last,
          ],
          if (rarely(3)) 'needs': ['algebra/m0'],
          if (rarely(3)) 'depth': 3,
          if (rarely(3)) 'pins': [_page, 'no page', 'https://b.org/$id.'],
          if (rarely(3))
            'style': {
              'never_name': ['Hats'],
            },
          if (!rarely(4))
            'cards': [
              for (final MapEntry(key: card, value: home) in goes.entries)
                if (home == id) card,
              if (rarely(150)) cards.keys.first,
            ]..shuffle(chance)
          else if (goes.containsValue(id))
            'cards': [
              for (final MapEntry(key: card, value: home) in goes.entries)
                if (home == id) card,
            ],
        },
    ],
  };
}

/// Makes the subject in [folder] the drafted one of [shape]: new modules, some
/// new cards, with a path for some.
void _draft(Directory folder, Json shape) {
  final ids = [
    for (final raw in shape['modules']! as List<Object?>) (raw! as Json)['id'],
  ];
  final planFile = File('${folder.path}/plan.json');
  final plan = _read(planFile)
    ..['modules'] = [
      for (final id in ids.toSet())
        if (id != 'Bad id')
          {
            'id': id, 'title': '$id', 'requires': <String>[], //
            'status': one(['ready', 'locked', 'generating', 'failed']),
          },
    ];
  planFile.writeAsStringSync(jsonEncode(plan));
  final file = File('${folder.path}/cards.json');
  final cards = _read(file);
  final old = [...cards.keys];
  final added = [for (var at = 0; at < chance.nextInt(5); at++) 'x$at'];
  for (final (at, id) in added.indexed) {
    cards[id] = {
      'module': one(ids), 'order': 9 - at, 'front': 'What is it?', //
      'back': 'It is $id.', 'source': _page, 'origin': 'generated', 'rev': 1,
      'excerpt': rarely(40) ? 'not there' : 'The oil cools the moving parts',
      'requires': [if (rarely(3)) one(rarely(40) ? added : old)],
      'created': firstTime, 'suspended': rarely(),
    };
  }
  file.writeAsStringSync(jsonEncode(cards));
  if (rarely(2)) {
    File('${folder.path}/paths.json').writeAsStringSync(
      jsonEncode({
        for (final id in ['x0', 'x2', 'c0-1']) id: {'rev': 7},
      }),
    );
  }
}

_Job _invented(Directory home, int at) {
  final subject = rarely(50) ? 'dynamic-programming' : 'chemistry';
  final python = Directory('${home.path}/python$at')..createSync();
  final dart = Directory('${home.path}/dart$at')..createSync();
  inventSubjects(python, [subject]);
  final folder = Directory('${python.path}/subjects/$subject');
  _settle(folder);
  copySubjects(python, dart);
  final cards = {
    for (final MapEntry(key: id, value: card) in _read(
      File('${folder.path}/cards.json'),
    ).entries)
      id: (card! as Json)['module']! as String,
  };
  final shape = _shape(cards);
  Directory? copy;
  if (shape case {'modules': List<Object?> _} when rarely(2)) {
    copy = Directory('${home.path}/copy$at')..createSync();
    copySubjects(python, copy);
    _draft(Directory('${copy.path}/subjects/$subject'), shape as Json);
  }
  return (
    subject: rarely(60) ? 'nothing' : subject,
    python: python,
    dart: dart,
    copy: copy,
    shape: File('${home.path}/shape$at.json')
      ..writeAsStringSync(jsonEncode(shape)),
    isDry: rarely(6),
  );
}

void main() {
  test('a subject gets the same new modules as in Python', () async {
    final home = Directory.systemTemp.createTempSync('tutor_reshape');
    addTearDown(() => home.deleteSync(recursive: true));
    final key = File('${home.path}/key')..writeAsStringSync('secret');
    final jobs = [for (var at = 0; at < _cases; at++) _invented(home, at)];
    const now = firstTime * 2;
    final twin =
        (await askPython('reshape_twin.py', {
              'page': _page,
              'text': _text,
              'at': now,
              'cases': [
                for (final job in jobs)
                  {
                    'root': job.python.path, 'subject': job.subject, //
                    'plan': job.shape.path, 'copy': job.copy?.path,
                    'dry': job.isDry,
                  },
              ],
            }))!
            as List<Object?>;
    var done = 0;
    var drafted = 0;
    final refusals = <String>{};
    for (final (at, job) in jobs.indexed) {
      final all = fakeCurriculum(
        job.dart,
        key: key,
        model: (_, _, _) => throw StateError('no model is asked'),
        pages: {_page: _text},
        clock: () => now,
      );
      List<String> found;
      try {
        found = await reshapeSubject(
          all,
          job.subject,
          job.shape,
          copy: switch (job.copy) {
            null => null,
            final copy => SubjectStore(copy, warn: printOnFailure),
          },
          isDry: job.isDry,
        );
        done++;
        if (!found.join().contains(' 0 new')) drafted++;
      } on RequestError catch (error) {
        printOnFailure('refused: ${error.message}');
        found = [error.code.word, error.message];
        refusals.add(error.message.replaceAll(RegExp('[^a-z ]'), ''));
      }
      final why = 'case $at: ${job.shape.readAsStringSync()}';
      expect(
        [for (final line in found) line.replaceAll(job.dart.path, 'ROOT')],
        [
          for (final line in twin[at]! as List<Object?>)
            '$line'.replaceAll(job.python.path, 'ROOT'),
        ],
        reason: why,
      );
      expect(_written(job.dart), _written(job.python), reason: why);
    }
    printOnFailure(
      '$done done, $drafted drafted; refused: ${refusals.join('\n')}',
    );
    expect(done, greaterThan(50));
    expect(drafted, greaterThan(15));
    expect(refusals.length, greaterThan(8));
  });
}

Map<String, String> _written(Directory root) => {
  for (final MapEntry(key: name, value: text) in filesOf(root).entries)
    if (!name.endsWith('.lock')) name: text.replaceAll(root.path, 'ROOT'),
};
