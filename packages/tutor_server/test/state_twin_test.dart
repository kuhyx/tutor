/// The signed states and due times for leetcode-guard: byte for byte as Python
/// writes them, after the same changes of the cards and the log.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/module_state.dart';
import 'package:tutor_server/src/module_status.dart';
import 'package:tutor_server/src/review_due.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';

import 'subjects.dart';
import 'twin.dart';

typedef _Step = (String kind, int now, String subject, Object? data);

final List<String> _guarded = [...guardedSubjects];
final UlidGenerator _ids = UlidGenerator(random: chance);

Json _event(SubjectStore store, String subject, int at) {
  final kind = one([
    'taught', 'taught', 'review', 'review', 'review', 'untaught', //
    'flag', 'checked', 'unchecked', 'subject_archive',
  ]);
  return {
    'dev': one(['pc', 'phone']),
    'eid': _ids.next(at: at),
    'k': kind,
    'at': at,
    's': subject,
    if (kind != 'subject_archive')
      'c': one([...store.cards(subject).keys, 'gone']),
    if (kind == 'taught') 'session': one(['', 'help-1', 'other']),
    if (kind == 'taught' && rarely(3)) 'phone': true,
    if (kind == 'review') ...{
      'r': one([1, 2, 3, 4]),
      'rev': one([1, 2]),
    },
    if (kind == 'flag') ...{
      'rev': one([1, 2]),
      'reason': 'no',
    },
    if (kind == 'unchecked') 'src': 'read',
  };
}

/// Steps that fit the folder [root].
List<_Step> _steps(Directory root) {
  final store = SubjectStore(root, warn: printOnFailure);
  var now = firstTime + 300 * hour + 123;
  return [
    for (var left = 3 + chance.nextInt(6); left > 0; left--)
      if (one(_guarded) case final subject)
        switch (one(['start', 'events', 'events', 'events', 'cards', 'plan'])) {
          'events' => (
            'events',
            now += hour + chance.nextInt(999),
            subject,
            [
              for (var more = 1 + chance.nextInt(6); more > 0; more--)
                _event(store, one(_guarded), now - more),
            ],
          ),
          'cards' => (
            'cards',
            now += hour,
            subject,
            {
              for (final MapEntry(key: id, value: card)
                  in store.cards(subject).entries)
                if (!rarely(6))
                  id: {...card.toJson(), 'suspended': rarely(4), 'rev': 2},
            },
          ),
          final kind => (kind, now += hour, subject, null),
        },
  ];
}

/// Files that were there before: help sessions, rows of another PC, damage.
void _before(Directory root, File otherKey) {
  final sessions = Directory('${root.path}/sessions')..createSync();
  for (final (name, subject, card) in [
    ('help-1', _guarded.first, 'c0-1'),
    ('help-2', one(_guarded), 'c1-1'),
  ]) {
    final start = {
      'type': 'start',
      'struggle': true,
      'subject': subject,
      'card': card,
      'logged_at': '2026-10-0${1 + chance.nextInt(9)}T12:00:00+02:00',
    };
    File('${sessions.path}/$name.jsonl')
        .writeAsStringSync('${jsonEncode(start)}\n{"type": "more"}\n');
  }
  File('${sessions.path}/bad.jsonl').writeAsStringSync('{"type"\n');
  File('${sessions.path}/empty.jsonl').writeAsStringSync('');
  if (rarely(2)) {
    LearnedState(
      root,
      keyFile: otherKey,
      warn: printOnFailure,
    ).backfill(firstTime / 1000 + chance.nextInt(2000000));
  }
  if (rarely(6)) {
    File('${root.path}/module_held.json').writeAsStringSync(
      one(['[]', '{', '{"version": 2}', '{"version": 1, "subjects": []}']),
    );
  }
  if (rarely(10)) {
    File('${root.path}/review_due.json')
        .writeAsStringSync(one(['[]', '{"entries": [1]}']));
  }
}

void _do(LearnedState state, _Step step) {
  final (kind, now, subject, data) = step;
  final store = WatchedStore(state, () => now);
  switch (kind) {
    case 'start':
      state.backfill(now / 1000);
    case 'events':
      WatchedLog(state, () => now).append((data! as List).cast<Json>());
    case 'cards':
      final cards = {
        for (final MapEntry(key: id, :value) in (data! as Json).entries)
          id: CardRecord.fromJson(value! as Json),
      };
      store.commit(subject, store.needMeta(subject), Change(cards: cards));
    default:
      final plan = store.plan(subject);
      store.commit(subject, store.needMeta(subject), Change(plan: plan));
  }
}

Json _seen(SubjectStore store) => {
  for (final subject in _guarded)
    subject: [
      {
        for (final MapEntry(key: module, value: status) in cardStatuses(
          store,
          subject,
        ).entries)
          module: [status.held, status.why],
      },
      dueTimes(store, subject),
    ],
};

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('tutor_state'));
  tearDown(() => folder.deleteSync(recursive: true));

  test('the signed files are as in Python', () async {
    final key = File('${folder.path}/key')..writeAsStringSync('mine\n');
    final other = File('${folder.path}/other')..writeAsStringSync('theirs');
    final cases = <(Directory ours, Directory theirs, List<_Step> steps)>[];
    for (var i = 0; i < 80; i++) {
      final ours = Directory('${folder.path}/dart$i')..createSync();
      final theirs = Directory('${folder.path}/python$i')..createSync();
      inventSubjects(ours, _guarded);
      _before(ours, other);
      for (final MapEntry(key: path, value: text) in filesOf(ours).entries) {
        File('${theirs.path}$path')
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(text);
      }
      cases.add((ours, theirs, _steps(ours)));
    }
    final python =
        (await askPython('state_twin.py', {
              'key': key.path,
              'folders': [
                for (final (_, theirs, steps) in cases)
                  {
                    'root': theirs.path,
                    'steps': [
                      for (final (kind, now, subject, data) in steps)
                        [kind, now, subject, data],
                    ],
                  },
              ],
            }))!
            as List<Object?>;
    final words = <String>{};
    for (final (at, (ours, theirs, steps)) in cases.indexed) {
      final state = LearnedState(ours, keyFile: key, warn: printOnFailure);
      for (final step in steps) {
        _do(state, step);
      }
      final store = SubjectStore(ours, warn: printOnFailure);
      expect(jsonDecode(jsonEncode(_seen(store))), python[at], reason: '$at');
      final files = filesOf(ours);
      expect(files, filesOf(theirs), reason: 'case $at');
      final rows = files['/module_state.json'] ?? '';
      for (final word in ['"done": true', '"done": false']) {
        if (rows.contains(word)) words.add(word);
      }
      final held = files['/module_held.json'] ?? '';
      for (final list in ['untaught', 'unreviewed', 'flagged', 'help']) {
        if (RegExp('"$list": \\[\n').hasMatch(held)) words.add(list);
      }
    }
    expect(words, hasLength(6), reason: 'the cases are too easy: $words');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('without a key nothing is written, and it says so', () {
    final said = <String>[];
    final root = Directory('${folder.path}/none')..createSync();
    LearnedState(
      root,
      keyFile: File('${folder.path}/no-key'),
      warn: said.add,
    ).backfill(1);
    expect(root.listSync(), isEmpty);
    expect(said, contains(endsWith('no signing key')));
  });
}
