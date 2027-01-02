import 'dart:io';

import 'package:crdt_sync/crdt_sync.dart';
import 'package:rtdb_relay_dart/rtdb_relay_pc.dart' hide RequestError;
import 'package:rtdb_relay_dart/rtdb_relay_testing.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/relay/claim.dart';
import 'package:tutor_server/src/relay/connection.dart';
import 'package:tutor_server/src/relay/live_trace.dart';
import 'package:tutor_server/src/relay/tree.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/trace.dart';

const _weak = Argon2Params(memoryKiB: 64, iterations: 1, parallelism: 1);
const _request = '01ARZ3NDEKTSV4RRFFQ69G5FAV';
const _session = '20261003-100000-ab12';
const _meta = 'sessions/$_session/meta';
const _claim = 'requests/$_request/claim';

void main() {
  late LiveRtdb live;
  late Tree tree;
  var now = 1791000000.0;
  final logged = <String>[];
  void log(String level, String line) => logged.add('$level $line');

  setUp(() async {
    now = 1791000000;
    logged.clear();
    final folder = Directory.systemTemp.createTempSync('tutor_claim');
    addTearDown(() => folder.deleteSync(recursive: true));
    live = await LiveRtdb.start();
    addTearDown(live.close);
    tree = await openTree(
      log,
      environment: const {},
      endpoint: Endpoint(live.url, () async => token),
      passphraseFile: File('${folder.path}/p')..writeAsStringSync('open'),
      params: _weak,
    );
    addTearDown(tree.close);
    await tree.put('requests/$_request/req', {'kind': 'turn'});
  });

  Claim claimOf(
    String worker, {
    bool isLocal = false,
    Duration renewEvery = const Duration(minutes: 1),
  }) => Claim(
    tree,
    _request,
    worker,
    () => now,
    log: log,
    isLocal: isLocal,
    renewEvery: renewEvery,
  );

  /// Waits until [isDone]; a write that fails is tried for 1.3 seconds.
  Future<void> until(Future<bool> Function() isDone) async {
    for (var left = 1000; !await isDone(); left--) {
      if (left == 0) fail('it never came: ${live.root}');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<Json?> busy() async =>
      (await tree.get(_meta) as Json?)?['busy'] as Json?;

  test('a live lease is refused, an old one is a second try', () async {
    final first = claimOf('w1');
    expect(await first.take(), isTrue);
    expect(first.attempt, 1);
    expect(await tree.get(_claim), {
      'by': 'w1',
      'lease_until': 1791000300000,
      'attempt': 1,
      'phase': 'claimed',
      'at': 1791000000000,
    });
    expect(await claimOf('w2').take(), isFalse);
    now += 301;
    final later = claimOf('w2');
    expect(await later.take(), isTrue);
    expect(later.attempt, 2);
  });

  test('a request that the app took back is not served', () async {
    await tree.delete('requests/$_request');
    expect(await claimOf('w1').take(), isFalse);
    expect(await tree.get('requests/$_request'), isNull);
  });

  test('phases and thoughts show while the lease is renewed', () async {
    final claim = claimOf('w1')
      ..session = _session
      ..text = 'żółw'
      ..progress = TracePublisher(
        tree,
        _session,
        _request,
        every: const Duration(minutes: 1),
        log: log,
      );
    expect(await claim.take(), isTrue);
    claim.keep();
    await until(() async => await busy() != null);
    expect(await busy(), {
      'rid': _request,
      'phase': 'claimed',
      'since': 1791000000000,
      'text': 'żółw',
    });
    now += 5;
    claim
      ..phase = .thinking
      ..showTrace(
        Trace(warn: fail)..chunks.add({'kind': 'thinking', 'text': 'hm'}),
      );
    await until(() async => (await busy())?['phase'] == 'thinking');
    expect((await busy())!['since'], 1791000005000);
    final node = await tree.get(_claim) as Json?;
    expect(node?['phase'], 'thinking');
    expect(node?['lease_until'], 1791000305000);
    await until(
      () async => await tree.get('sessions/$_session/progress') != null,
    );

    final watch = Stopwatch()..start();
    await claim.stop();
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    expect(await claim.clearBusy(), isTrue);
    expect(await tree.get('sessions/$_session'), isNull);
    expect(logged, isEmpty);
  });

  test('the lease is renewed by itself, also when it was lost', () async {
    final claim = claimOf('w1', renewEvery: const Duration(milliseconds: 20));
    await claim.take();
    claim.keep();
    now += 60;
    await until(
      () async => (await tree.get(_claim) as Json?)?['at'] == 1791000060000,
    );
    await tree.put(_claim, {'by': 'w2'});
    await until(() async => logged.isNotEmpty);
    await claim.stop();
    expect(logged.first, contains('lost to another writer'));
    expect((await tree.get(_claim) as Json?)?['by'], 'w2');
  });

  test('without a session there is nothing to clear', () async {
    final before = live.root.toString();
    expect(await claimOf('w1').clearBusy(), isTrue);
    expect(live.root.toString(), before);
  });

  test('while the database is away a claim says so and goes on', () async {
    final claim = claimOf('w1', isLocal: true)..session = _session;
    expect(await claim.take(), isTrue);
    expect(claim.attempt, 1);
    final port = Uri.parse(live.url).port;
    await live.close();
    // Else the database of a test beside this one may get the port.
    final held = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    addTearDown(held.close);
    held.listen((socket) => socket.destroy());
    claim
      ..keep()
      ..phase = .publishing;
    await until(() async => logged.length >= 2);
    await claim.stop();
    expect(await claim.clearBusy(), isFalse);
    expect(logged, everyElement(contains('was not written')));
  });
}
