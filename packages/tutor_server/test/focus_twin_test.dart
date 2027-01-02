/// The requests about the focus projects are answered as in Python.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:focus_project/focus_project.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/relay/focus_handlers.dart';
import 'package:tutor_server/src/store.dart';

import 'handler_rig.dart';
import 'relay_rig.dart';
import 'subjects.dart';

/// A Saturday in October 2026; the clocks change three weeks later.
const double _begin = 1791000000;
final _first = Day.of(DateTime.fromMillisecondsSinceEpoch(1791000000000));

/// How many days after the first one [now] is.
int _daysAt(double now) {
  final day = Day.of(DateTime.fromMillisecondsSinceEpoch((now * 1000).round()));
  var many = 0;
  while (_first + many < day) {
    many++;
  }
  return many;
}

const _names = [
  'Mock test', 'Żółw ½ & ćma', '日本', 'A name that is much longer than an id',
  '-- a very long name, with its end at a - dash --', 'project', //
];
const _ids = [
  'mock-test', 'mock-test-2', 'zo-w-12-cma', 'zow-1-2-cma', 'project', //
  'project-2', 'a-name-that-is-much-longer-than-an-id', 'nobody',
];
const _uploads = ['01M4RBCX52MMHCK7K73E6KV9AA', '01M4RBCX52MMHCK7K73E6KV9AB'];
const _heads = {
  'image/png': [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a],
  'image/jpeg': [0xff, 0xd8, 0xff],
  'image/webp': [82, 73, 70, 70, 0, 0, 0, 0, 87, 69, 66, 80],
};

String _day(int from, int many) => '${_first + (from + chance.nextInt(many))}';

Json _range(int from, int many, int long) {
  final start = from + chance.nextInt(many);
  return {
    'start': '${_first + start}',
    'end': '${_first + (start + chance.nextInt(long))}',
  };
}

Json _fields(int today) => {
  'name': one(_names),
  ..._range(today - 1, 4, 30),
  if (!rarely(12))
    'replaces': [
      'reading',
      for (final gate in ['leetcode', 'tutor'])
        if (rarely(2)) gate,
    ],
  'daily_minutes': one([30, 90, 120, 240, 240]),
  'unlock_minutes': one([0, 20, 30, 30, 200]),
  if (!rarely(3)) 'subjects': [one(pickSubjects.take(2).toList())],
  if (rarely(2)) 'site_patterns': ['*.example.com', 'github.com'],
  if (rarely(2)) 'work_url': one(['', 'https://example.com/a?b=1']),
};

Json _interview(int today) => {
  ..._fields(today),
  'start': '${_first + (today + (rarely(3) ? 1 : 0))}',
  'end': '${_first + (today + 18)}',
  'daily_minutes': 240,
  'kind': 'interview',
  if (!rarely(9))
    'test_at':
        '${_first + (today + (rarely(9) ? 19 : 18))}T1${chance.nextInt(9)}:30',
  if (rarely(2)) 'invite_url': 'https://example.com/invite',
  if (rarely(2))
    'trips': [_range(today, 12, 9), if (rarely(3)) _range(today, 20, 4)]
  else if (!rarely(6))
    'no_trip': true,
};

/// An image in parts, sometimes damaged, and the request that names it.
(List<List<Object?>>, Json) _file() {
  final mime = one(_heads.keys.toList());
  final bytes = Uint8List.fromList([
    ..._heads[rarely() ? 'image/png' : mime]!,
    for (var many = chance.nextInt(40); many > 0; many--) chance.nextInt(256),
  ]);
  final text = base64.encode(bytes);
  final half = text.length ~/ 2;
  final upload = one(_uploads);
  return (
    [
      if (!rarely())
        [
          'uploads/$upload',
          {
            'c0001': text.substring(0, half),
            if (!rarely())
              'c0002': rarely() ? '?' : text.substring(half, text.length),
          },
        ],
    ],
    {
      if (!rarely(12)) 'upload': upload,
      'chunks': 2,
      if (!rarely(12)) 'sha256': '${sha256.convert(rarely(9) ? [1] : bytes)}',
      'mime': mime,
    },
  );
}

HandlerStep _step(double now, int today, Map<String, String> card) {
  HandlerStep ask(
    String kind,
    Json body, [
    List<List<Object?>> writes = const [],
  ]) => (now: now, kind: kind, body: body, writes: writes);
  final id = rarely(3) ? one(_ids) : 'mock-test';
  switch (chance.nextInt(24)) {
    case < 3:
      return ask('focus_create', _fields(today));
    case < 5:
      return ask('focus_create', {
        ..._interview(today),
        if (!rarely(3)) 'name': 'Mock test',
      });
    case < 7:
      return ask('focus_update', {
        'id': id,
        ..._fields(today),
        if (!rarely(4)) 'name': 'Mock test',
        if (!rarely(3)) ...{
          'start': '$_first',
          'end': '${_first + (18 + chance.nextInt(2) * chance.nextInt(9))}',
          'daily_minutes': one([200, 240, 300]),
          'unlock_minutes': one([30, 40]),
        },
      });
    case 7:
      return ask('focus_end', {
        'id': id,
        if (rarely(2)) 'day': _day(today - 1, 6),
      });
    case < 14:
      final isCard = rarely(3);
      final subject = one(pickSubjects.take(2).toList());
      return ask('focus_event', {
        'event': isCard ? 'card' : one(['start', 'checkin', 'checkin', 'stop']),
        'ts':
            (now * 1000).round() -
            one([0, 0, 60000, 600000, -90000, if (rarely()) 49 * 3600000]),
        'platform': one(['phone', 'pc']),
        if (isCard && !rarely(6)) 'subject': subject,
        if (isCard) 'card': rarely(5) ? 'none' : card[subject],
      });
    case < 18:
      return ask('focus_status', {});
    case < 20:
      return ask('focus_trip', {'id': id, ..._range(today, 16, 5)});
    case 20:
      final saturday = (DateTime.saturday - (_first + today).weekday) % 7;
      return ask('focus_weekend', {
        'id': id,
        'saturday': rarely(6)
            ? _day(today, 9)
            : '${_first + (today + saturday + 7 * chance.nextInt(3))}',
        'trip': rarely(2),
      });
    case 21:
      final (writes, file) = _file();
      return ask('focus_evidence', {
        'id': id,
        'milestone': one(['rules', 'rules', 'slot']),
        'kind': 'file',
        ...file,
      }, writes);
    default:
      final (kind, value) = one<(String, Object?)>([
        ('tap', null),
        ('tap', true),
        ('score', 71),
        ('score', 71.5),
        ('score', 'high'),
        ('slot', '${_first + (today + 9)}T10:00'),
        ('slot', 'soon'),
        ('slot_confirm', null),
      ]);
      return ask('focus_evidence', {
        'id': id,
        'milestone': one([
          'rules', 'slot', 'mock', 'environment', 'phone:${_first + 7}', //
          'trip_ask:${_first + 7}',
        ]),
        'kind': kind,
        'value': ?value,
      });
  }
}

void main() {
  test('each answer and each file is that of Python', () async {
    final seen = <String, int>{};
    for (var run = 0; run < 8; run++) {
      final rig = await RelayRig.open();
      final store = rig.engine.all.subjects;
      final card = {
        for (final subject in pickSubjects.take(2))
          subject: store.cards(subject).keys.first,
      };
      final projects = FocusProjects(
        directory: Directory('${rig.home.path}/focus'),
        keyFile: File('${rig.home.path}/no_key'),
        leetcodeLedger: File('${rig.home.path}/no_ledger'),
        trackerEnv: File('${rig.home.path}/no_tracker'),
        clock: () => DateTime.fromMillisecondsSinceEpoch(rig.ms),
        log: (line) => rig.log('WARNING', line),
      );
      final twin = HandlerTwin(
        rig,
        env: const {
          'FOCUS_PROJECT_DATA': '~~/focus',
          'FOCUS_PROJECT_KEY': '~~/no_key',
          'FOCUS_PROJECT_LEETCODE_LEDGER': '~~/no_ledger',
          'KUHYTRACK_ENV': '~~/no_tracker',
        },
      );
      var now = _begin;
      final steps = <HandlerStep>[
        if (run > 0)
          (
            now: now,
            kind: 'focus_create',
            body: {
              ...run.isEven ? _fields(0) : _interview(0),
              'name': 'Mock test',
              'start': '$_first',
              'end': '${_first + 18}',
              'replaces': ['reading'],
              'daily_minutes': 240,
              'unlock_minutes': 30,
              'subjects': ['algebra'],
              if (run.isOdd) 'test_at': '${_first + 18}T10:30',
            },
            writes: const <List<Object?>>[],
          ),
        for (var at = 0; at < 70; at++)
          _step(
            now += one([20, 300, 600, 1200, 1200, 4000, 30000]),
            _daysAt(now),
            card,
          ),
      ];
      final said = await twin.check(
        FocusHandlers(projects).byKind,
        steps,
        left: const ['uploads'],
        // What `datetime` says of a bad time, in words of our own.
        soften: (said) => said.replaceAll(
          "Invalid isoformat string: 'soon'",
          'slot must be a naive local ISO datetime',
        ),
      );
      for (final (at, step) in steps.indexed) {
        final isRefused = said[at] is List;
        seen.update(
          '${step.kind}${isRefused ? ' refused' : ''}',
          (many) => many + 1,
          ifAbsent: () => 1,
        );
      }
    }
    for (final kind in [
      'focus_create', 'focus_update', 'focus_end', 'focus_event', //
      'focus_status', 'focus_trip', 'focus_weekend', 'focus_evidence',
    ]) {
      expect(seen[kind] ?? 0, greaterThan(2), reason: '$kind: $seen');
      if (kind == 'focus_status') continue;
      expect(seen['$kind refused'] ?? 0, greaterThan(0), reason: '$seen');
    }
  });
}
