/// Random subjects for a comparison with Python.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/store.dart';

/// When the first event is, in ms.
const int firstTime = 1790000000000;

/// In ms.
const int hour = 3600 * 1000;

/// One of them asks the guard.
const pickSubjects = [
  'algebra',
  'leetcode-easy-algorithms-in-typescript',
  'żuk',
];

/// The same for each run.
final chance = Random(11);

/// One of [all] by chance.
T one<T>(List<T> all) => all[chance.nextInt(all.length)];

/// True once in [often] times.
bool rarely([int often = 8]) => chance.nextInt(often) == 0;

/// Writes a data folder with random plans, cards and answers of [subjects].
void inventSubjects(Directory root, [List<String> subjects = pickSubjects]) {
  final events = <Json>[];
  final ids = UlidGenerator(random: chance);
  for (final subject in subjects) {
    final modules = [
      for (var at = 0; at <= 2 + chance.nextInt(2); at++) 'm$at',
    ];
    final cards = <String, Json>{};
    for (final (at, module) in modules.indexed) {
      for (var order = 1; order <= 1 + chance.nextInt(3); order++) {
        cards['c$at-$order'] = {
          'module': module,
          'order': rarely() ? 1 : order,
          'front': 'What is $order?',
          'back': 'It is ${'ż' * chance.nextInt(300)}.',
          'source': 'https://en.wikipedia.org/wiki/A',
          'excerpt': 'it is what it is and no more',
          'requires': [
            if (cards.isNotEmpty && rarely(3)) one([...cards.keys]),
          ],
          'rev': 1 + chance.nextInt(2),
          'origin': 'generated',
          'created': firstTime,
          'suspended': rarely(),
        };
      }
    }
    final plan = {
      'rev': 1,
      'status': rarely() ? 'draft' : 'approved',
      'notes': '',
      'modules': [
        for (final (at, module) in modules.indexed)
          {
            'id': module,
            'title': 'Module $at',
            'summary': '',
            'requires': [if (at > 0 && rarely(2)) modules[at - 1]],
            'depth': 1 + at,
            'prefixes': <String>[],
            'status': one([
              'ready', 'ready', 'ready', 'mastered', 'locked', //
              'generating', 'failed',
            ]),
            'recall': 0.0,
            'cards': 0,
            'error': null,
            if (rarely()) 'needs': ['${one(subjects)}/m0'],
            if (rarely()) 'waiting': ['${one(subjects)}/m1'],
          },
      ],
    };
    final meta = {
      'title': 'About $subject',
      'goal': 'To know it',
      'status': one(['active', 'active', 'completed', 'review_only']),
      'created': firstTime,
      'plan_rev': 1,
      'rev': 1,
      'origin': 'generated',
      'error': null,
    };
    final folder = Directory('${root.path}/subjects/$subject')
      ..createSync(recursive: true);
    for (final (name, data) in [
      ('meta', meta),
      ('plan', plan),
      ('cards', cards),
    ]) {
      File('${folder.path}/$name.json').writeAsStringSync(jsonEncode(data));
    }
    var at = firstTime;
    void log(String kind, String? card, [Json more = const {}]) => events.add({
      'dev': one(['pc', 'phone']),
      'eid': ids.next(at: at),
      'k': kind,
      'at': at,
      's': subject,
      'c': ?card,
      ...more,
    });
    final share = chance.nextInt(4);
    for (final card in cards.keys) {
      if (chance.nextInt(3) >= share) continue;
      log('taught', card);
      for (var left = chance.nextInt(4); left > 0; left--) {
        at += one([60000, hour, 21 * hour, 90 * hour]);
        log('review', card, {
          'r': one([1, 2, 3, 3, 4]),
          'rev': 1,
          if (rarely()) 'src': 'drill',
        });
      }
      if (rarely()) log('flag', card, {'rev': 1, 'reason': ''});
    }
    if (rarely(12)) log('subject_archive', null);
  }
  File('${root.path}/log.jsonl').writeAsStringSync(
    [for (final event in events) '${jsonEncode(event)}\n'].join(),
  );
}

/// Copies the subjects and the log of the data folder [from].
void copySubjects(Directory from, Directory to) {
  for (final file in Directory(
    '${from.path}/subjects',
  ).listSync(recursive: true).whereType<File>()) {
    final copy = File('${to.path}${file.path.substring(from.path.length)}');
    copy.parent.createSync(recursive: true);
    file.copySync(copy.path);
  }
  File('${from.path}/log.jsonl').copySync('${to.path}/log.jsonl');
}

/// The text of each file under [root], by its path there.
Map<String, String> filesOf(Directory root) => {
  for (final file in root.listSync(recursive: true).whereType<File>())
    file.path.substring(root.path.length): file.readAsStringSync(),
};
