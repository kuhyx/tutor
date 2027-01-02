import 'dart:convert';
import 'dart:io';

import 'package:crdt_sync/crdt_sync.dart';
import 'package:rtdb_relay_dart/rtdb_relay_pc.dart' hide RequestError;
import 'package:rtdb_relay_dart/rtdb_relay_testing.dart';
import 'package:test/test.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/outage.dart';
import 'package:tutor_server/src/relay/connection.dart';
import 'package:tutor_server/src/relay/done_map.dart';
import 'package:tutor_server/src/relay/failure.dart';
import 'package:tutor_server/src/relay/tree.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/session.dart';
import 'package:tutor_server/src/store.dart';

import 'difference.dart';
import 'twin.dart';

const _weak = Argon2Params(memoryKiB: 64, iterations: 1, parallelism: 1);
const _now = 1791000000.0;

Object _raised(List<Object?> at) => switch (at) {
  ['coded', final String code, final Json extra] => RequestError(
    RequestCode.values.firstWhere((one) => one.word == code),
    'why',
    extra: extra,
  ),
  ['outage_of', final String reason, final int? until] => RequestError(
    .badRequest,
    'why',
    outage: ClaudeUnavailable(reason, until),
  ),
  ['outage', final String reason, final int? until] => ClaudeUnavailable(
    reason,
    until,
  ),
  ['session', final String why] => SessionError(why),
  ['card', final String why] => CardError(why),
  ['value', final String why] => FormatException(why),
  _ => throw StateError('$at'),
};

final List<List<Object?>> _errors = [
  for (final code in RequestCode.values)
    for (final extra in <Json>[
      {},
      for (final reason in [...FailReason.values.map((one) => one.wire), 'odd'])
        {'reason': reason, 'resets_at': 7},
      {'reason': null},
      {'next': 'review_module', 'module': 'm'},
      {'next': 'reviews_due'},
      {'next': 'odd'},
    ])
      ['coded', code.word, extra],
  for (final kind in ['outage', 'outage_of'])
    for (final reason in ['rate_limit', 'overloaded', 'network']) ...[
      [kind, reason, null],
      [kind, reason, 1791000000],
    ],
  ['session', 'it said nothing'],
  ['card', 'card.yaml: no front'],
  ['value', 'not this'],
];

String _line(Object? id, Object? at, [Object? device = 'd']) => jsonEncode({
  'rid': id,
  'at': at,
  'dev': device,
  'kind': 'turn',
  'result': {'ok': true},
});

void main() {
  late Directory folder;
  late LiveRtdb live;
  final logged = <String>[];
  void log(String level, String line) => logged.add('$level $line');

  setUp(() async {
    logged.clear();
    folder = Directory.systemTemp.createTempSync('relay_base');
    addTearDown(() => folder.deleteSync(recursive: true));
    live = await LiveRtdb.start();
    addTearDown(live.close);
  });

  Endpoint endpoint() => Endpoint(live.url, () async => token);

  Future<Tree> opened(String passphrase) async {
    final secret = File('${folder.path}/password')
      ..writeAsStringSync('$passphrase\n');
    final tree = await openTree(
      log,
      environment: {'TUTOR_SYNC_NAMESPACE': 'sandbox/slot1'},
      endpoint: endpoint(),
      passphraseFile: secret,
      params: _weak,
    );
    addTearDown(tree.close);
    return tree;
  }

  test('failures, the done map and the sealed tree are as in Python', () async {
    final tree = await opened('open up');
    final nodes = <String, Object?>{
      'live': {'session': 'ż', 'since': 7},
      'requests/r1/result': {'ok': true, 'at': 5, 'part': 0.5},
      'sessions/s1/meta': {'busy': null, 'n': 3, 'rev': 4},
      'rev/stats': 9,
    };
    for (final MapEntry(key: path, :value) in nodes.entries) {
      await tree.put(path, value);
    }
    final text = [
      _line('a', _now),
      _line('b', '${_now - 5}', null),
      _line('old', _now - 31 * 24 * 3600),
      '{"rid": "cut',
      '[1]',
      '{"rid": "x"}',
      _line(7, _now - 9, 3),
      _line('a', _now + 1, 'later'),
      '',
    ].join('\n');
    final ids = ['a', 'b', 'old', 'x', '7', 'new', 'none'];
    final python =
        (await askPython('relay_base_twin.py', {
              'errors': _errors,
              'done': {
                'folder': folder.path,
                'text': text,
                'now': _now,
                'ids': ids,
              },
              'tree': {
                'url': live.url,
                'token': token,
                'namespace': 'sandbox/slot1',
                'passphrase': 'open up',
                'params': {'memory_kib': 64, 'iterations': 1, 'parallelism': 1},
                'read': nodes.keys.toList(),
                'write': {
                  'sessions/s2/msgs': {
                    'm0001': {'text': 'from Python', 'at': 1.5},
                  },
                },
              },
            }))!
            as Json;

    for (final (at, other) in (python['failures']! as List).indexed) {
      final mine = failureNode(failureOf(_raised(_errors[at])));
      expect(
        differenceOf(jsonDecode(jsonEncode(mine)), other),
        isNull,
        reason: '${_errors[at]}',
      );
    }

    final file = File('${folder.path}/dart.jsonl')..writeAsStringSync(text);
    final done = DoneMap(file, _now, log: log)
      ..add(
        'new',
        at: 1791000000.5,
        device: 'żółw',
        kind: 'turn',
        result: {'ok': true, 'x': 1.0},
      );
    expect(logged, hasLength(3));
    expect({
      'rows': [for (final id in ids) done[id]],
      'devices': [for (final id in ids) done.deviceOf(id)],
      'text': file.readAsStringSync(),
    }, python['done']);

    expect(python['clear'], treeClear);
    expect(python['units'], {
      for (final MapEntry(:key, :value) in treeUnits.entries)
        key: value.toList(),
    });
    expect(python['read'], {
      ...nodes,
      'sessions/s1/meta': {'n': 3, 'rev': 4},
    });
    expect(await tree.get('sessions/s2/msgs/m0001/text'), 'from Python');
    expect(jsonEncode(live.root), isNot(contains('from Python')));
    expect((live.root! as Map).keys, ['sandbox']);
  });

  test('without the right passphrase nothing is read or written', () async {
    await opened('right');
    final before = jsonEncode(live.root);
    for (final wrong in ['wrong', '']) {
      await expectLater(opened(wrong), throwsA(isA<SetupError>()));
    }
    final locked = await connectTree(environment: {}, endpoint: endpoint());
    await expectLater(locked.put('live', 1), throwsA(isA<RtdbError>()));
    await expectLater(locked.get('live'), throwsA(isA<RtdbError>()));
    expect(jsonEncode(live.root), before);
  });

  test('a mistyped namespace is refused', () {
    expect(relayNamespace({}), '');
    for (final said in [
      'sandbox',
      'sandbox/',
      'sandbox/A',
      'sandbox/a/b',
      '/',
    ]) {
      expect(
        () => relayNamespace({'TUTOR_SYNC_NAMESPACE': said}),
        throwsA(isA<SetupError>()),
      );
    }
  });

  test('a path without a rule is refused, also in a merge', () async {
    final tree = await opened('open up');
    await expectLater(tree.put('new/node', 1), throwsA(isA<E2eLayoutError>()));
    await expectLater(
      tree.patch('sessions/s1/meta/n', {'a': 1}),
      throwsA(isA<E2eLayoutError>()),
    );
  });

  test('a bug names its type and no more', () {
    final failed = failureOf(StateError('secret'));
    expect(failed.code, RequestCode.workerError);
    expect(failed.message, 'worker error: StateError');
  });

  test('the worker keeps its name', () async {
    final name = await workerId(folder);
    expect(isDeviceId(name), isTrue);
    expect(await workerId(folder), name);
  });
}
