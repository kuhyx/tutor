@TestOn('linux')
library;

import 'dart:convert';
import 'dart:math';

import 'package:test/test.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/learning_fold.dart';
import 'package:tutor_server/src/log_order.dart';
import 'package:tutor_server/src/store.dart';

import 'twin.dart';

final _random = Random(5);

T _one<T>(List<T> all) => all[_random.nextInt(all.length)];

const int _start = 1790000000000;
const int _hour = 3600 * 1000;

/// A log that is clean, in the order of the file and not of the time.
List<Json> _log() {
  final ids = UlidGenerator(random: _random);
  final events = <Json>[];
  var at = _start;
  for (var i = 0; i < 80; i++) {
    at += _one([0, 20000, 59999, 60000, _hour, 30 * _hour, 200 * _hour]);
    final kind = _one([
      'review', 'review', 'review', 'review', 'review', 'taught', //
      'taught', 'untaught', 'review_undo', 'flag', 'unchecked', 'checked',
      'subject_archive', 'new_cap',
    ]);
    final answers = [
      for (final event in events)
        if (event['k'] == 'review') event['eid']! as String,
    ];
    events.add({
      'dev': _one(['pc', 'phone', 'tablet']),
      // Some ids are of an earlier time than the one before them.
      'eid': UlidGenerator(random: _random)
          .next(at: at - _one([0, 0, 0, 50 * _hour])),
      'k': kind,
      'at': at,
      if (kind != 'new_cap') 's': _one(['a', 'a', 'b']),
      if (kind != 'new_cap' && kind != 'subject_archive') 'c': _one(['x', 'y']),
      ...switch (kind) {
        'review' => {
          'r': _one([1, 1, 2, 3, 3, 4]),
          'rev': _one([1, 1, 2]),
          if (_random.nextInt(4) == 0) 'src': 'drill',
        },
        'review_undo' => {
          'of': answers.isEmpty ? ids.next(at: at) : _one(answers),
        },
        'flag' => {
          'rev': _one([1, 2]),
          'reason': '',
        },
        'unchecked' => {'src': 'read'},
        'new_cap' => {'n': 4, 'day': '2026-10-10'},
        _ => <String, Object?>{},
      },
      if ((kind == 'taught' || kind == 'checked') && _random.nextBool())
        'phone': true,
      if (kind == 'taught' && _random.nextBool()) 'session': 's$i',
    });
  }
  // One event twice, as after a repair.
  return events..add({...events[3], 'eid': ids.next(at: at)});
}

List<Object?> _card(CardFold card) => [
  card.taughtAt,
  card.session,
  card.fsrsState,
  [
    for (final (at, rating) in card.reviews) [at, rating],
  ],
  card.revs,
  card.flagRevs.toList()..sort(),
  card.newAt,
  card.appGood,
  card.unchecked,
  card.phone,
  [card.struggle(1), card.struggle(2)],
];

List<Object?> _ids(List<Json> events) => [
  for (final event in events) event['eid'],
];

/// One for all logs, as Python has one for the whole program.
final _fresh = UlidGenerator();

Json _answer(List<Json> events) {
  final out = foldEvents(events);
  final said = <String, Object?>{
    'cards': {
      for (final MapEntry(key: (subject, card), value: state)
          in out.cards.entries)
        '$subject $card': _card(state),
    },
    'kept': _ids(out.kept),
    'lists': [out.dropped, out.ignored, out.undone],
    'taught': [
      out.taughtIds('a').toList()..sort(),
      out.pcTaughtIds('a').toList()..sort(),
    ],
    'stranded': _ids(strandedEvents(events, 'pc')),
    'copies': [
      for (final event in freshCopies(events, 'pc', 5, _fresh, warn: (_) {}))
        {...event, 'eid': (event['eid']! as String).substring(0, 10)},
    ],
  };
  out.leaveOut({'a'});
  said['left'] = [out.cards.length, _ids(out.kept)];
  return said;
}

void main() {
  test('the fold and the log order are as in Python', () async {
    final logs = [for (var i = 0; i < 300; i++) _log()];
    final python = (await askPython('fold_twin.py', logs))! as List<Object?>;
    var copies = 0;
    var dropped = 0;
    for (final (at, events) in logs.indexed) {
      final said = jsonDecode(jsonEncode(_answer(events))) as Json;
      expect(said, python[at], reason: 'log $at');
      copies += (said['copies']! as List<Object?>).length;
      dropped += ((said['lists']! as List<Object?>).first! as List).length;
    }
    expect(copies, greaterThan(50));
    expect(dropped, greaterThan(50));
  });
}
