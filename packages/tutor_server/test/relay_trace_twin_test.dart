import 'dart:async';

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/relay/live_trace.dart';
import 'package:tutor_server/src/relay/tree.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/trace.dart';

import 'difference.dart';
import 'twin.dart';

/// The database: it notes each write and fails as often as it is told.
class _Recorder implements Tree {
  final List<List<Object?>> calls = [];
  int failing = 0;

  Future<void> _take(List<Object?> call) async {
    calls.add(call);
    if (failing == 0) return;
    failing--;
    throw const RtdbError('away');
  }

  @override
  Future<Object?> put(String path, Object? value) =>
      _take(['put', path, value]);

  @override
  Future<void> patch(String path, Json values) =>
      _take(['patch', path, values]);

  @override
  Future<void> delete(String path) => _take(['delete', path]);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Json _thought(String text) => {'kind': 'thinking', 'text': text};

const Json _tool = {'kind': 'tool', 'name': 'Read', 'input': 'a.py'};

final _plays = <List<Json>>[
  [
    {
      'trace': 'a',
      'chunks': [_thought('I '), _thought('see'), _tool],
    },
    {
      'trace': 'a',
      'chunks': [_thought(' more')],
    },
    {'trace': 'a'},
    {
      'trace': 'b',
      'chunks': [_thought('again')],
      'draft': 'Żó😀',
      'epoch': 1,
    },
    {'trace': 'b', 'draft': 'Żó😀łw!'},
    {
      'trace': 'b',
      'draft': '',
      'epoch': 2,
      'chunks': [_tool],
    },
    {'trace': 'b', 'draft': 'New'},
    {'trace': 'a', 'draft': 'third', 'epoch': 1},
    {'clear': true},
    {'clear': true},
  ],
  [
    {'clear': true},
    {'trace': 'a'},
    {'trace': 'a', 'draft': 'text first', 'failing': 2},
    {'clear': true, 'failing': 1},
    {
      'trace': 'a',
      'chunks': [_tool],
      'draft': 'text first and then',
      'failing': 1,
    },
    {'clear': true},
    {
      'trace': 'a',
      'chunks': [_tool],
    },
  ],
  [
    {
      'trace': 'a',
      'chunks': [_tool],
      'failing': 1,
    },
    {'clear': true},
  ],
];

const _bodies = <Json>[
  {},
  {'device': 'phone'},
  {'device': 'desktop'},
  {'device': 3},
];

Future<Json> _play(List<Json> steps) async {
  final db = _Recorder();
  final traces = <Object?, Trace>{};
  final logged = <String>[];
  final publisher = TracePublisher(
    db,
    's1',
    'r1',
    every: Duration.zero,
    log: (level, line) => logged.add('$level $line'),
  );
  final run = publisher.run();
  final cleared = <bool>[];
  var failures = 0;
  for (final step in steps) {
    failures += db.failing = step['failing'] as int? ?? 0;
    if (step['clear'] == true) {
      cleared.add(await publisher.clear());
      continue;
    }
    final trace = traces[step['trace']] ??= Trace(warn: fail);
    trace
      ..chunks.addAll([
        for (final chunk in step['chunks'] as List? ?? const <Json>[])
          TraceStep.from(chunk as Map),
      ])
      ..draft = step['draft'] as String? ?? trace.draft
      ..draftEpoch = step['epoch'] as int? ?? trace.draftEpoch;
    publisher.update(trace);
    await pumpEventQueue();
  }
  publisher.stop();
  await run;
  expect(logged, hasLength(failures));
  return {'calls': db.calls, 'cleared': cleared};
}

void main() {
  test('the live trace is written as in Python', () async {
    final python =
        (await askPython('relay_trace_twin.py', {
              'bodies': _bodies,
              'plays': _plays,
            }))!
            as Json;
    final mine = {
      'every': [
        for (final body in _bodies) traceInterval(body).inMilliseconds / 1000,
      ],
      'plays': [for (final steps in _plays) await _play(steps)],
    };
    expect(differenceOf(mine, python), isNull);
  });
}
