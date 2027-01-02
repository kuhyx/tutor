/// A merge of subjects says and writes the same as in Python, or refuses for
/// the same reason.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/merge_map.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_merger.dart';

import 'fake_curriculum.dart';
import 'subjects.dart';
import 'twin.dart';

const _cases = 120;
const _subjects = [
  'algebra', 'chemistry', 'mysql-8-for-timed-sql-coding-tests-joins-and', //
  'zoology',
];

Json _read(File file) => jsonDecode(file.readAsStringSync()) as Json;

/// Gives the ids of [subject] its own names, as two subjects seldom share one,
/// and brings it to rest.
void _settle(Directory root, String subject, Directory files) {
  final own = rarely(12) ? 'c' : subject[0];
  final folder = Directory('${files.path}/subjects/$subject');
  String renamed(String text) => text.replaceAllMapped(
    RegExp(r'"([cm])(\d(-\d)?)"'),
    (found) => '"$own${found[1]}${found[2]}"',
  );
  for (final name in ['plan', 'cards']) {
    final file = File('${folder.path}/$name.json');
    file.writeAsStringSync(renamed(file.readAsStringSync()));
  }
  final planFile = File('${folder.path}/plan.json');
  final plan = _read(planFile);
  if (!rarely(25)) plan['status'] = 'approved';
  if (rarely(4)) {
    plan['history'] = [
      {'rev': 0, 'notes': 'żółw'},
    ];
  }
  for (final raw in plan['modules']! as List<Object?>) {
    final module = raw! as Json;
    if (module['status'] == 'generating' && !rarely(25)) {
      module['status'] = 'ready';
    }
    for (final key in ['needs', 'waiting']) {
      if (rarely(16)) {
        final other = one(_subjects);
        module[key] = [if (rarely(2)) other else '$other/${other[0]}m0'];
      } else {
        module.remove(key);
      }
    }
  }
  planFile.writeAsStringSync(jsonEncode(plan));
  final metaFile = File('${folder.path}/meta.json');
  final meta = _read(metaFile)
    ..['created'] = firstTime + chance.nextInt(3)
    ..['rev'] = 1 + chance.nextInt(9);
  if (!rarely(25)) meta['status'] = 'active';
  if (rarely(3)) meta['goal'] = 'Read https://a.org/$subject, and learn.';
  metaFile.writeAsStringSync(jsonEncode(meta));
  void add(String name, Object data) =>
      File('${folder.path}/$name').writeAsStringSync(jsonEncode(data));
  final cards = [..._read(File('${folder.path}/cards.json')).keys];
  if (rarely(2)) {
    add('concepts.json', [
      for (final card in cards)
        {
          'name': one(['oil', 'gear', card]), 'card': card, //
          'at': rarely(5) ? null : firstTime + chance.nextInt(5),
        },
    ]);
  }
  if (rarely(2)) {
    add('paths.json', {
      for (final card in cards)
        card: {
          'rev': 1,
          'path': {'opening': card},
        },
    });
  }
  if (rarely(3)) {
    add('pinned.json', {
      '${own}m0': ['https://b.org/$subject'],
      '${own}m1': rarely(2) ? 'broken' : <String>[],
    });
  }
  if (rarely(3)) {
    add('coverage.json', {
      '${own}m1': {'missing': <String>[]},
    });
  }
  if (rarely(40)) add('strange.json', <String>[]);
  if (rarely(3)) {
    add('profile.json', {
      'subject': subject, 'diagrams': rarely(2), 'card_style': 'Short.', //
      for (final slot in [
        'domain', 'background', 'history', 'prereq_example', //
        'drill_example', 'visuals', 'check_rule', 'concepts', 'specifics',
        'textbook', 'analogy', 'neutral_example',
      ])
        if (!rarely(150)) slot: one(['', '$slot one', '$slot of $subject']),
    });
  }
}

/// The log of [root] with the new names of the cards, or an empty one.
void _rename(Directory root) {
  final log = File('${root.path}/log.jsonl');
  final lines = [
    if (!rarely(3))
      for (final line in log.readAsLinesSync())
        if (jsonDecode(line) case final Json event)
          if (event['k'] != 'subject_archive')
            jsonEncode({
              ...event,
              'c': '${(event['s']! as String)[0]}${event['c']}', //
              if (event['k'] == 'review') 'dur_ms': 900,
            }),
  ];
  final reviews = [
    for (final line in lines)
      if (jsonDecode(line) case {'k': 'review'} && final Json review) review,
  ];
  final ids = UlidGenerator(random: chance);
  log.writeAsStringSync(
    [
      for (final line in lines) '$line\n',
      for (final review in reviews)
        if (rarely(9))
          '${jsonEncode({
            'dev': 'phone', 'eid': ids.next(at: firstTime * 2), //
            'k': 'review_undo', 'at': firstTime * 2, 's': review['s'],
            'c': review['c'], 'of': review['eid'],
          })}\n',
    ].join(),
  );
}

List<String> _arguments() {
  final sources = [
    for (final subject in _subjects)
      if (!rarely(3)) subject,
    if (rarely(40)) 'nothing',
    if (rarely(40)) 'Bad id',
  ]..shuffle(chance);
  if (sources.isEmpty) sources.add('algebra');
  final into = rarely(3)
      ? one(['all', 'all', 'all', 'gone', 'Bad', one(_subjects)])
      : one(sources);
  return [
    ...sources, '--into', into, //
    '--title', one(['All of it', ' Żółw ', if (rarely(20)) 'x' * 130]),
    if (rarely(5)) ...[
      '--goal',
      one(['To know', 'https://a.org/b']),
    ],
    if (rarely(5)) '--dry-run',
  ];
}

/// Files beside the subjects that may name one.
void _others(Directory root) {
  void add(String name, String text) => File('${root.path}/$name')
    ..createSync(recursive: true)
    ..writeAsStringSync(text);
  if (rarely(4)) {
    final asked = ['algebra/ac0-1', 'zoology/zc1-1'];
    add('draw-cards-asked.json', jsonEncode(asked));
  }
  if (rarely(3)) {
    add('subject_merges.json', '{"gone": "${one(_subjects)}", "x y": "z"}');
  }
  if (rarely()) add('review/a/now.json', '{"s": "${one(_subjects)}"}');
  if (rarely(3)) add('notes.json', '{"text": "a algebra b", "k": "algebra-2"}');
  if (rarely(20)) {
    for (var n = 0; n < 7; n++) {
      add('more/$n.json', 'state:${_subjects.first}:m:1');
    }
  }
}

final _eid = RegExp('"eid": "(0[0-9A-Z]{25})"|"of": "(0[0-9A-Z]{25})"');

/// The files of [root] as text. The new ids of the log become numbers, and the
/// name of the folder becomes `ROOT`.
Map<String, String> _written(Directory root, Set<String> known) {
  final numbers = <String, int>{};
  final files = filesOf(root);
  final log = files['/log.jsonl'] ?? '';
  files['/log.jsonl'] = log.replaceAllMapped(_eid, (found) {
    final id = found[1] ?? found[2]!;
    return known.contains(id)
        ? found[0]!
        : 'new ${numbers.putIfAbsent(id, () => numbers.length)}';
  });
  return {
    for (final MapEntry(key: name, value: text) in files.entries)
      // Each is signed at its own time.
      if (!name.endsWith('.lock')) name: text.replaceAll(root.path, 'ROOT'),
  };
}

Never _nobody() => throw StateError('a merge asks no model');

Future<Json> _noModel(String rules, String prompt, Json form) => _nobody();

void main() {
  const model = _noModel;
  test('a merge writes the same as in Python', () async {
    final home = Directory.systemTemp.createTempSync('tutor_merge');
    addTearDown(() => home.deleteSync(recursive: true));
    final key = File('${home.path}/key')..writeAsStringSync('secret');
    final jobs = <(Directory, Directory, List<String>, Set<String>)>[];
    for (var at = 0; at < _cases; at++) {
      final python = Directory('${home.path}/python$at')..createSync();
      final dart = Directory('${home.path}/dart$at')..createSync();
      inventSubjects(python, _subjects);
      for (final subject in _subjects) {
        _settle(python, subject, python);
      }
      _rename(python);
      _others(python);
      for (final file in python.listSync(recursive: true).whereType<File>()) {
        File('${dart.path}${file.path.substring(python.path.length)}')
          ..createSync(recursive: true)
          ..writeAsBytesSync(file.readAsBytesSync());
      }
      final log = File('${python.path}/log.jsonl').readAsStringSync();
      final known = {
        for (final found in RegExp('0[0-9A-Z]{25}').allMatches(log)) found[0]!,
      };
      jobs.add((python, dart, _arguments(), known));
    }
    const at = firstTime * 2 + 1000;
    final twin =
        (await askPython('merge_twin.py', {
              'key': key.path,
              'at': at,
              'cases': [
                for (final (python, _, words, _) in jobs)
                  {'root': python.path, 'args': words},
              ],
            }))!
            as List<Object?>;
    var merged = 0;
    final refusals = <Object?>{};
    for (final (number, (python, dart, words, known)) in jobs.indexed) {
      final all = fakeCurriculum(dart, key: key, model: model, clock: () => at);
      String option(String name) =>
          words.contains(name) ? words[words.indexOf(name) + 1] : '';
      Object found;
      try {
        final lines = SubjectMerger(all, openSession: (_) => null).merge(
          words.sublist(0, words.indexOf('--into')),
          into: option('--into'),
          title: option('--title'),
          goal: option('--goal'),
          isDry: words.contains('--dry-run'),
        );
        found = [lines, MergeMap(dart).resolve(words.first)];
        merged++;
      } on RequestError catch (error) {
        found = [error.code.word, error.message];
        refusals.add(error.message.replaceAll(RegExp('[^a-z ]'), ''));
      }
      final why = 'case $number: $words';
      expect(
        jsonDecode(jsonEncode(found).replaceAll(dart.path, 'ROOT')),
        jsonDecode(jsonEncode(twin[number]).replaceAll(python.path, 'ROOT')),
        reason: why,
      );
      expect(_written(dart, known), _written(python, known), reason: why);
    }
    printOnFailure('$merged merged; refused: ${refusals.join('\n')}');
    expect(merged, greaterThan(40));
    expect(refusals.length, greaterThan(8));
  });
}
