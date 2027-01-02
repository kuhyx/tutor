import 'dart:async';

import 'package:crdt_sync/crdt_sync.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/relay/worker.dart';

import 'relay_rig.dart';
import 'sync_rig.dart';

const _stop = {'session': '20261003-100000-ab12'};
const _soon = Duration(milliseconds: 5);
const _meta = '$treeRoot/meta';
const _beat = 'presence/workers/$rigWorker';

void main() {
  late RelayRig rig;
  late SyncRig syncs;
  final calls = <String>[];

  setUp(() async {
    calls.clear();
    rig = await RelayRig.open();
    syncs = SyncRig(rig);
    await syncs.restart();
    rig.live.log.clear();
  });

  RelayWorker workerWith(
    RequestHandler stop, {
    Future<void> Function()? unlockTree,
    Duration drain = const Duration(seconds: 5),
  }) {
    final worker = RelayWorker(
      rig.parts,
      server: rig.serverWith({'stop': stop}),
      curriculum: syncs.sync,
      unlockTree: unlockTree ?? () async => calls.add('unlock'),
      takePhone: () async => calls.add('phone'),
      jobs: [
        (
          name: 'work',
          every: _soon,
          isLater: false,
          run: () async => calls.add('work'),
        ),
        (
          name: 'broken work',
          every: const Duration(minutes: 1),
          isLater: false,
          run: () async => throw StateError('a bug'),
        ),
      ],
      waits: WorkerWaits(
        retries: const [_soon],
        refresh: _soon,
        drain: drain,
        look: _soon,
      ),
    );
    addTearDown(worker.stop);
    return worker;
  }

  Future<void> ask(int number) => rig.tree.put(
    'requests/${requestId(number)}/req',
    rig.request('stop', _stop),
  );

  Future<bool> isAnswered(int number) async =>
      await rig.at('requests/${requestId(number)}/result') != null;

  bool hasLogged(String text) => rig.logged.any((line) => line.contains(text));

  test('it starts when the database is back, serves and leaves', () async {
    rig.live.failing['PUT $_meta'] = 503;
    final worker = workerWith((context) async => {'n': 1})..start();
    await rig.until(() async => hasLogged('the start of the relay failed'));
    expect(calls, isEmpty);
    rig.live.failing.clear();
    await worker.ready;
    expect(await rig.at('meta'), treeMeta);
    expect(calls, isNot(contains('unlock'))); // it was open
    await ask(1);
    await rig.until(() => isAnswered(1));
    await rig.until(() async => await rig.at(_beat) != null);
    await rig.until(
      () async => calls.where((call) => call == 'work').length > 2,
    );
    expect(rig.logged, contains(contains('broken work failed')));
    final before = calls.where((call) => call == 'phone').length;
    await rig.tree.put('phone/$rigPhone/taken/x', {'n': 1});
    await rig.until(
      () async => calls.where((call) => call == 'phone').length > before,
    );
    await rig.until(() async => await rig.at('rev/stats') != null);
    await worker.stop();
    expect(rig.live.at('$treeRoot/$_beat'), isNull);
    final now = calls.length;
    await Future<void>.delayed(_soon * 10);
    expect(calls, hasLength(now));
  });

  test('a failed refresh is logged and runs again', () async {
    final worker = workerWith((context) async => {})..start();
    await worker.ready;
    await rig.engine.start();
    rig.live.failing['PUT $treeRoot/live'] = 500;
    await rig.until(() async => hasLogged('the refresh failed'));
    rig.live.failing.clear();
    await rig.until(() async => await rig.at('live') != null);
  });

  test('a locked tree is unlocked at each try', () async {
    final sealer = rig.tree.client.sealer;
    rig.tree.client.sealer = null;
    final worker = workerWith(
      (context) async => {},
      unlockTree: () async {
        calls.add('unlock');
        if (calls.length < 3) throw E2eLockedError('no password');
        rig.tree.client.sealer = sealer;
      },
    )..start();
    await worker.ready;
    expect(calls.where((call) => call == 'unlock'), hasLength(3));
  });

  test('the end waits for the request that runs, but not for ever', () async {
    final begun = Completer<void>();
    final over = Completer<void>();
    final worker = workerWith((context) async {
      begun.complete();
      await over.future;
      return {};
    })..start();
    await worker.ready;
    await ask(1);
    await begun.future;
    var isStopped = false;
    final stopping = worker.stop().whenComplete(() => isStopped = true);
    await ask(2); // comes too late
    await Future<void>.delayed(_soon * 10);
    expect(isStopped, isFalse);
    over.complete();
    await stopping;
    const requests = '$treeRoot/requests';
    expect(rig.live.at('$requests/${requestId(1)}/result'), isNotNull);
    expect(rig.live.at('$requests/${requestId(2)}/claim'), isNull);
  });

  test('a request that hangs is left', () async {
    final begun = Completer<void>();
    final worker = workerWith((context) {
      begun.complete();
      return Completer<Never>().future;
    }, drain: _soon * 4)..start();
    await worker.ready;
    await ask(1);
    await begun.future;
    rig.live.failing['DELETE $treeRoot/$_beat'] = 500;
    await worker.stop();
    expect(rig.logged, contains(contains('the beat stays')));
  });

  test('a worker that never was up writes nothing when it ends', () async {
    await workerWith((context) async => {}).stop();
    expect(rig.live.log, isEmpty);
  });
}
