@TestOn('linux')
library;

import 'dart:convert';

import 'package:test/test.dart';
import 'package:tutor_server/src/relay/request.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';

import 'difference.dart';
import 'subjects.dart';
import 'twin.dart';

const _device = '0123abcd-0123-0123-0123-0123456789ab';
const _ulid = '01KZZZZZZZZZZZZZZZZZZZZZZZ';

/// What may be right for a field of this name, by its look.
final Map<String, List<Object?>> _likely = {
  'session': ['20261003-100000-ab12', '20261003-100000-ab1g'],
  'device': ['phone', 'desktop', 'tv'],
  'dev': [_device],
  'kind': ['focus', 'interview', 'lab', 'scenario', 'file', 'slot'],
  'op': ['start', 'run', 'get', 'stop'],
  'event': ['start', 'card', 'end'],
  'platform': ['pc', 'phone'],
  'choice': ['go_deeper', 'review_only', 0, 3],
  'prompt_id': [_ulid],
  'upload': [_ulid],
  'rating': ['got_it', 'again', 'good'],
  'start': ['2026-10-03'],
  'end': ['2026-10-04', '2026-10-02', '2027-02-29'],
  'saturday': ['2026-10-03', '2026-13-03'],
  'day': ['2026-10-03'],
  'test_at': ['2026-10-03T10:30', '2026-10-03T10:30:59', '2026-10-03T24:30'],
  'milestone': ['slot', 'trip:2026-10-03', 'X'],
  'sha256': ['a' * 64],
  'mime': ['image/png', 'image/gif'],
  'topic': ['joins-null', 'joins'],
  'difficulty': ['easy', 'hard', 'mid'],
  'lang': ['mysql', 'dart'],
  'intent': ['solved', 'chat'],
  'replaces': [
    ['tutor'],
    ['tutor', 'x'],
  ],
  'site_patterns': [
    ['*.example.com', 'a_b'],
    ['a/b'],
  ],
  'work_url': [
    'https://a.b/c?d',
    'HTTP://a',
    'https:///x',
    'ftp://a',
    'http://a b',
  ],
  'trips': [
    [
      {'start': '2026-10-03', 'end': '2026-10-04', 'x': 1},
    ],
    [
      {'start': '2026-10-05', 'end': '2026-10-04'},
    ],
  ],
  'modules': [
    'all',
    ['m0', 'm1'],
    [
      {'id': 'm0'},
    ],
  ],
  'grid': [
    [
      ['a', 'b'],
      <String>[],
    ],
    [
      ['a', 1],
    ],
  ],
  'last_result': [
    {
      'ok': true,
      'match': 1,
      'error': 'żółw 🐢',
      'rows': [for (var at = 0; at < 30; at++) at],
      'columns': 'a',
    },
  ],
  'confirm': [
    [
      {
        'name': ' t ',
        'properties': ['a', ' b'],
      },
    ],
    [
      {'name': 't', 'properties': <String>[]},
    ],
  ],
  'attach': [
    {'repo': 'tutor', 'path': 'a/b.dart'},
    {'repo': 'tutor', 'path': '../b.dart'},
    {'repo': 'tutor', 'commit': 'abcdef1'},
    {'repo': 'tutor', 'commit': 'abcdef1', 'path': 'a'},
  ],
  'visual': [
    {'figure': 1},
    '',
    'x',
  ],
  'minutes': [5, 4, 180, 181],
  'text': ['żółw', 'a' * 8000, 'a' * 8001, '🐢' * 2000, '🐢' * 2001],
  'requires': [
    ['a-1'],
    ['A'],
    [for (var at = 0; at < 49; at++) 'c$at'],
  ],
};

Object? _any() => one([
  null,
  true,
  false,
  0,
  1,
  7,
  -3,
  2.5,
  90,
  '',
  '  ',
  'a',
  'a-1',
  'żuk-2',
  'A b', //
  'abcdef012345', 'm0', 'a' * 49, 'x' * 2001, <Object?>[], ['a-1'], ['a', 1],
  <String, Object?>{}, '\u00a0', 'a\n',
]);

Json _request() {
  final kind = one([...requestKinds.keys]);
  final fields = requestKinds[kind]!.$2;
  return {
    'kind': rarely(40) ? one(['nope', "it's", null, 7]) : kind,
    'dev': rarely(40) ? one(['x', null, 7]) : _device,
    'created': rarely(40) ? one([-1, null, 'x', true]) : 1791000000000,
    if (rarely(2)) 'sent_at': rarely(20) ? 'x' : 1790999999000,
    if (!rarely(40))
      'body': {
        'extra': 1,
        for (final MapEntry(key: name, value: check) in fields.entries)
          name: _value(name, check),
      },
  };
}

/// Mostly a value that passes, so that the other fields are read as well.
Object? _value(String name, Object? Function(Object?) check) {
  Object? made() =>
      _likely.containsKey(name) && !rarely(3) ? one(_likely[name]!) : _any();
  for (var tries = 0; tries < 60; tries++) {
    final value = made();
    if (rarely(40)) return value;
    try {
      check(value);
      return value;
    } on FormatException {
      continue;
    }
  }
  return made();
}

Object? _read(Json stored) {
  try {
    final it = Request.of('0' * 26, stored);
    return [it.kind, it.lane.name, it.device, it.created, it.sentAt, it.body];
  } on RequestError catch (error) {
    return ['refused', error.code.word, error.message];
  }
}

void main() {
  test('the requests are read as in Python', () async {
    final asked = [
      for (var at = 0; at < 6000; at++) _request(),
      {..._request(), 'note': 'ż' * 7000},
    ];
    final python = (await askPython('request_twin.py', asked))! as Json;
    expect({
      for (final MapEntry(:key, value: (lane, fields)) in requestKinds.entries)
        key: [lane.name, fields.keys.toList()],
    }, python['kinds']);
    final read = <String>{};
    for (final (at, other) in (python['read']! as List<Object?>).indexed) {
      final mine = jsonDecode(jsonEncode(_read(asked[at])));
      expect(differenceOf(mine, other), isNull, reason: '${asked[at]}');
      if (mine case [final String kind, _, _, _, _, _]) read.add(kind);
    }
    expect(requestKinds.keys.toSet().difference(read), isEmpty);
  });
}
