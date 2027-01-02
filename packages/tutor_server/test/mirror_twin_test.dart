import 'dart:math';

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/relay/mirror.dart';
import 'package:tutor_server/src/store.dart';

import 'difference.dart';
import 'twin.dart';

const _ms = 1791000000000;
const List<(String, String?)> _listeners = [
  ('live', null),
  ('sessions/a', null),
  ('sessions/b', null),
  ('requests', null),
  ('requests', 'b'),
  ('presence/workers', null),
];
const _paths = [
  'live',
  'sessions',
  'sessions/a',
  'sessions/a/meta',
  'sessions/a/meta/busy',
  'sessions/a/msgs',
  'sessions/ab',
  'requests',
  'requests/a',
  'requests/b/claim',
  'requests/c/result',
  'presence/workers/w',
];

Object? _value(Random random, int depth) => switch (random.nextInt(8)) {
  0 || 1 when depth > 0 => <String, dynamic>{
    for (var left = random.nextInt(4); left > 0; left--)
      'abcd'[random.nextInt(4)]: _value(random, depth - 1),
  },
  2 => null,
  3 => kServerTime,
  4 => [1, _value(random, 0)],
  5 => 'żółw',
  6 => 1.5,
  _ => random.nextInt(9),
};

List<Object?> _heard(RtdbEvent event) => switch (event) {
  RtdbPut(:final path, :final data) => [
    'put',
    {'path': path, 'data': data},
  ],
  RtdbPatch(:final path, :final data) => [
    'patch',
    {'path': path, 'data': data},
  ],
  _ => throw StateError('$event'),
};

void main() {
  test('each listener hears the same as in Python', () async {
    final random = Random(7);
    final writes = [
      for (var left = 600; left > 0; left--)
        switch (random.nextInt(3)) {
          0 => [
            'patch',
            _paths[random.nextInt(_paths.length)],
            <String, dynamic>{
              for (final key in ['a', 'b', 'meta'])
                if (random.nextBool()) key: _value(random, 2),
            },
          ],
          final op => [
            if (op == 1 && random.nextInt(4) == 0) 'fill' else 'put',
            _paths[random.nextInt(_paths.length)],
            _value(random, 3),
          ],
        },
    ];
    final mirror = Mirror();
    final heard = [for (final _ in _listeners) <Object?>[]];
    for (final (at, (path, start)) in _listeners.indexed) {
      final on = mirror
          .listen(path, startAt: start)
          .listen((event) => heard[at].add(_heard(event)));
      addTearDown(on.cancel);
    }
    final asked = <Object?>[];
    for (final [op, path, value] in writes) {
      final at = path! as String;
      final stored = asStored(value, _ms);
      switch (op) {
        case 'put':
          mirror.put(at, stored);
        case 'fill':
          mirror.fill(at, stored);
        case _:
          final kept = stored as Json? ?? {};
          mirror.patch(at, {
            for (final key in (value! as Json).keys) key: kept[key],
          });
      }
      asked.add([
        for (final path in _paths) [mirror.at(path), mirror.knows(path)],
      ]);
    }
    await pumpEventQueue();
    final answer = await askPython('mirror_twin.py', {
      'ms': _ms,
      'listeners': [
        for (final (path, start) in _listeners) [path, start],
      ],
      'writes': writes,
      'asked': _paths,
    });
    final python = answer is Json ? answer : fail('no answer');
    for (final one in python['heard']! as List<Object?>) {
      // Python sends a patch of nothing when the range leaves no key.
      (one! as List<dynamic>).removeWhere(
        (event) => switch (event) {
          ['patch', {'data': null}] => true,
          _ => false,
        },
      );
    }
    expect(differenceOf({'heard': heard, 'asked': asked}, python), isNull);
  });

  test('who leaves hears nothing more', () async {
    final mirror = Mirror();
    final heard = <RtdbEvent>[];
    final on = mirror.listen('live').listen(heard.add);
    await pumpEventQueue();
    await on.cancel();
    mirror.put('live', {'session': 'a'});
    await pumpEventQueue();
    expect(heard, hasLength(1));
    expect(mirror.listeners, 0);
  });
}
