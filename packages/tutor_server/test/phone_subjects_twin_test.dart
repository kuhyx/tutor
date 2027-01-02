/// What a phone changed in the subjects is merged as in Python.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/feedback_log.dart';
import 'package:tutor_server/src/phone_hash.dart';
import 'package:tutor_server/src/phone_subjects.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';

import 'difference.dart';
import 'subjects.dart';
import 'twin.dart';

const _cases = 120;

Json _copy(Object? value) => jsonDecode(jsonEncode(value)) as Json;

Json _card(String module) => {
  'module': module,
  'order': 1 + chance.nextInt(5),
  'front': 'New ${chance.nextInt(99)}?',
  'back': rarely(9) ? 'ż' * 1500 : 'żółw 🐢',
  'source': 'https://en.wikipedia.org/wiki/B',
  'excerpt': 'so it is',
  if (rarely(2)) 'requires': ['c0-1'],
  'rev': chance.nextInt(5),
};

Json _module(String id) => {
  'id': id,
  'title': 'Module $id',
  'status': 'ready',
  'recall': 0.5,
  'depth': 2,
};

/// The subject as the phone had it, and what it sends of it.
class _Phone {
  new(Directory folder)
    : plan = _copy(readJson(File('${folder.path}/plan.json'))),
      cards = _copy(readJson(File('${folder.path}/cards.json'))),
      meta = _copy(readJson(File('${folder.path}/meta.json')));

  final Json plan;
  final Json cards;
  final Json meta;

  Object? _base(String hash) =>
      rarely(9) ? one<Object?>([null, '', 'another', 7]) : hash;

  Json _plan() {
    final base = planHash(Plan.fromJson(plan));
    final modules = plan['modules']! as List<Object?>;
    final first = modules.first! as Json;
    if (rarely(2)) first['title'] = 'Told ${chance.nextInt(9)}';
    if (rarely(3)) first['status'] = one(['locked', 'mastered']);
    if (rarely(3)) modules.add(_module('p${chance.nextInt(4)}'));
    if (rarely(6)) modules.removeLast();
    if (rarely(6)) plan['notes'] = 'n${chance.nextInt(9)}';
    if (rarely(9)) plan['rev'] = 9;
    final sent = _copy(plan);
    if (rarely(25)) sent['notes'] = 'x' * 700;
    if (rarely(40)) {
      (sent['modules']! as List<Object?>).addAll([
        for (var at = 0; at < 200; at++) _module('long-$at'),
      ]);
    }
    return {
      'base': _base(base),
      'plan': rarely(25) ? one<Object?>([null, 'x', <Object?>[]]) : sent,
    };
  }

  Json _cards() {
    final changes = <String, Object?>{};
    for (var many = chance.nextInt(4); many > 0; many--) {
      final id = rarely(3) ? 'n${chance.nextInt(4)}' : one([...cards.keys]);
      final old = cards[id] as Json?;
      final base = old == null
          ? hashOfNone
          : cardHash(CardRecord.fromJson(old));
      if (rarely(5) && old != null) {
        cards.remove(id);
      } else if (old == null || rarely(5)) {
        final fresh = _card('m0');
        if (utf8.encode(jsonEncode(fresh)).length < 1900) cards[id] = fresh;
        changes[id] = {'base': _base(base), 'card': fresh};
        continue;
      } else {
        old['front'] = 'Changed ${chance.nextInt(9)}';
      }
      changes[id] = {
        'base': _base(base),
        if (cards[id] case final card?) 'card': _copy(card),
      };
    }
    if (rarely(25)) changes['bad id!'] = {'card': _card('m0')};
    if (rarely(25)) changes['c0-1'] = one<Object?>(['x', 3, <Object?>[]]);
    return changes;
  }

  Object? set() => rarely(40)
      ? one<Object?>([null, 'x', <Object?>[]])
      : {
          if (rarely(2)) 'new': true,
          'meta': rarely(25)
              ? {'title': 3}
              : {
                  ...meta,
                  'title': one(['Mine', 'About it']),
                  'status': one(['active', 'completed', 'failed', 'draft']),
                  if (rarely()) ...{'error': 'why', 'error_kind': 'outage'},
                },
          if (!rarely(3)) 'plan': _plan(),
          if (!rarely(3)) 'cards': _cards(),
          if (rarely(2))
            'concepts': [
              {
                'name': one(['Żółw', 'żółw', 'STRASSE', 'straße', '']),
              },
              {
                'name': one<Object?>(['a', null, 7]),
              },
              if (rarely(5)) 'x',
            ],
        };
}

/// Sets what the PC changed in [file]: a list of keys down to each value.
void _change(File file, List<Object?> edits) {
  final data = jsonDecode(file.readAsStringSync()) as Object;
  for (final [keys as List<Object?>, value] in edits.cast<List<Object?>>()) {
    Object? node = data;
    for (final key in keys.take(keys.length - 1)) {
      node = key is int ? (node! as List<Object?>)[key] : (node! as Json)[key];
    }
    if (value == null) {
      (node! as Json).remove(keys.last);
    } else {
      (node! as Json)[keys.last! as String] = value;
    }
  }
  file.writeAsStringSync(jsonEncode(data));
}

void main() {
  late Directory home;
  setUp(() => home = Directory.systemTemp.createTempSync('tutor_changes'));
  tearDown(() => home.deleteSync(recursive: true));

  Json inventCase(int at) {
    final python = Directory('${home.path}/python$at')..createSync();
    inventSubjects(python);
    for (final subject in pickSubjects) {
      final folder = '${python.path}/subjects/$subject';
      if (rarely(2)) {
        File('$folder/concepts.json').writeAsStringSync(
          jsonEncode([
            {'name': 'ŻÓŁW', 'at': 1},
            {'at': 2},
          ]),
        );
      }
      if (rarely(2)) {
        _change(File('$folder/meta.json'), [
          [
            ['status'],
            one(['drafting', 'draft', 'failed']),
          ],
        ]);
      }
    }
    final phones = {
      for (final subject in pickSubjects)
        subject: _Phone(Directory('${python.path}/subjects/$subject')),
    };
    final known = {
      for (final MapEntry(key: subject, value: phone) in phones.entries)
        subject: [...phone.cards.keys],
    };
    final steps = <Json>[];
    for (var many = 1 + chance.nextInt(9); many > 0; many--) {
      final subject = one(pickSubjects);
      final folder = 'subjects/$subject';
      if (rarely(4)) {
        steps.add({
          'file': '$folder/plan.json',
          'edits': [
            [
              [
                'modules',
                0,
                one(['title', 'status']),
              ],
              'ready',
            ],
            [
              ['rev'],
              2 + chance.nextInt(5),
            ],
          ],
        });
      } else if (rarely(4)) {
        steps.add({
          'file': '$folder/cards.json',
          'edits': [
            [
              [one(known[subject]!)],
              if (rarely(3)) null else _card('m0'),
            ],
          ],
        });
      } else {
        steps.add({
          'subject': rarely(9) ? 'of-the-phone' : subject,
          'device': rarely(9) ? 'other' : 'tel',
          'id': 'set${rarely(9) ? 1 : many}',
          'sent': jsonDecode(jsonEncode(phones[subject]!.set())),
          'at': 1790000000000 + many,
        });
      }
    }
    final dart = Directory('${home.path}/dart$at')..createSync();
    for (final MapEntry(key: name, value: text) in filesOf(python).entries) {
      File('${dart.path}$name')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(text);
    }
    return {'root': python.path, 'steps': steps};
  }

  test('each set of changes is merged as in Python', () async {
    final cases = [for (var at = 0; at < _cases; at++) inventCase(at)];
    final twin =
        (await askPython('phone_subjects_twin.py', cases))! as List<Object?>;
    final seen = {'taken': 0, 'clashed': 0, 'made': 0};
    for (final (at, one) in cases.indexed) {
      final root = Directory('${home.path}/dart$at');
      final reports = FeedbackLog(root, now: DateTime.now);
      final phones = PhoneSubjects(
        SubjectStore(root, warn: printOnFailure),
        reports,
      );
      final said = <Object?>[];
      for (final step in (one['steps']! as List<Object?>).cast<Json>()) {
        if (step['file'] case final String name) {
          _change(File('${root.path}/$name'), step['edits']! as List<Object?>);
          continue;
        }
        final answer = phones.take(
          step['subject']! as String,
          step['device']! as String,
          step['id']! as String,
          step['sent'],
          step['at']! as int,
        );
        said.add(answer);
        final kind = answer['conflict'] == true ? 'clashed' : 'taken';
        seen[kind] = seen[kind]! + 1;
      }
      String plain(String text) => text
          .replaceAll(root.path, '<root>')
          .replaceAll(one['root']! as String, '<root>');
      Object? told(Object? rows) => [
        for (final row in rows! as List<Object?>)
          [
            for (final key in ['category', 'text', 'phone_change'])
              (row! as Json)[key],
          ],
      ];
      final [theirs, theirReports] = twin[at]! as List<Object?>;
      expect(differenceOf(said, theirs), isNull, reason: 'case $at');
      expect(
        plain(jsonEncode(told(reports.read()))),
        plain(jsonEncode(told(theirReports))),
      );
      Json files(Directory folder) => {
        for (final MapEntry(:key, :value) in filesOf(folder).entries)
          if (!key.contains('feedback'))
            // The edits of the PC are in the style of each test.
            key: key.endsWith('.json') ? jsonDecode(value) : value,
      };
      final mine = files(root);
      expect(
        differenceOf(mine, files(Directory(one['root']! as String))),
        isNull,
        reason: 'case $at',
      );
      if (mine.keys.any((name) => name.contains('of-the-phone/meta'))) {
        seen['made'] = seen['made']! + 1;
      }
    }
    expect(seen.values, everyElement(greaterThan(9)), reason: '$seen');
  });
}
