import 'dart:async';

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart' hide RequestHandler;
import 'package:test/test.dart';
import 'package:tutor_server/src/relay/background.dart';
import 'package:tutor_server/src/relay/inbox.dart';
import 'package:tutor_server/src/relay/log_wake.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/relay/worker_beat.dart';
import 'package:tutor_server/src/store.dart';

import 'relay_rig.dart';

const _stop = {'session': '20261003-100000-ab12'};

void main() {
  late RelayRig rig;
  final served = <String>[];
  setUp(() async {
    served.clear();
    rig = await RelayRig.open();
  });

  Future<Json> serve(RequestContext context) async {
    served.add(context.request.rid);
    return {};
  }

  test('only what this worker can serve is served, by id', () async {
    final stop = rig.request('stop', _stop);
    final later = rig.ms * 2;
    final inbox = Inbox(
      rig.parts,
      rig.serverWith({'stop': serve, 'subject_new': serve}),
    );
    final requests = {
      requestId(3): {
        'req': stop,
        'claim': {'by': rigWorker, 'lease_until': later, 'attempt': 1},
      },
      requestId(0): {'req': stop},
      requestId(1): {
        'req': rig.request('subject_new', {'text': 'x'}),
      },
      requestId(2): {
        'req': stop,
        'claim': {'by': 'other', 'lease_until': later},
      },
      requestId(4): {
        'req': stop,
        'result': {'ok': true, 'at': rig.ms},
      },
      requestId(6): {
        'claim': {'by': 'x'},
      },
      requestId(7): 'junk',
      requestId(8): {'req': 'junk'},
      'not-a-ulid': {'req': stop},
    };
    for (final MapEntry(:key, :value) in requests.entries) {
      if (value case {'req': final Object request}) {
        await rig.tree.put('requests/$key/req', request);
      }
    }
    inbox
      ..take(RtdbPut('/', requests))
      ..scan();
    await rig.until(() async => rig.done[requestId(8)] != null);
    await rig.until(() async => rig.done[requestId(1)] != null);
    expect(served.toSet(), {requestId(0), requestId(1), requestId(3)});
    expect(
      served.indexOf(requestId(0)),
      lessThan(served.indexOf(requestId(3))),
    );
    expect(rig.logged.where((line) => line.contains('ULID')), hasLength(1));
    await rig.until(() async => inbox.isIdle);

    inbox
      ..isDraining = true
      ..take(RtdbPut('/${requestId(9)}/req', stop));
    await pumpEventQueue();
    expect(served, hasLength(3));
  });

  test('a stream brings a request, and old ones are deleted', () async {
    final background = Background(rig.log);
    addTearDown(background.stop);
    final inbox = Inbox(rig.parts, rig.serverWith({'stop': serve}));
    final old = {
      'req': rig.request('stop', _stop),
      'result': {'ok': true, 'at': 5},
    };
    for (final number in [5, 6]) {
      for (final MapEntry(:key, :value) in old.entries) {
        await rig.tree.put('requests/${requestId(number)}/$key', value);
      }
    }
    final failing = 'DELETE $treeRoot/requests/${requestId(6)}';
    rig.live.failing[failing] = 503;
    background
      ..follow('requests', rig.tree.listen('requests'), inbox.take)
      ..every(const Duration(milliseconds: 20), 'scan', () async {
        inbox.scan();
        await inbox.collect();
      });
    await rig.until(() async => rig.live.listeners == 1);
    await rig.tree.put(
      'requests/${requestId(0)}/req',
      rig.request('stop', _stop),
    );
    await rig.until(
      () async => await rig.at('requests/${requestId(0)}/result') != null,
    );
    await rig.until(
      () async => await rig.at('requests/${requestId(5)}/req') == null,
    );
    expect(await rig.at('requests/${requestId(6)}/req'), isNotNull);
    rig.live.failing.clear();
    await rig.until(
      () async => await rig.at('requests/${requestId(6)}/req') == null,
    );
    expect(served, [requestId(0)]);
  });

  test('what was not served is tried again by a later scan', () async {
    final inbox = Inbox(rig.parts, rig.serverWith({'stop': serve}));
    final stop = rig.request('stop', _stop);
    final claim = 'GET $treeRoot/requests/${requestId(0)}/claim';
    await rig.tree.put('requests/${requestId(0)}/req', stop);
    rig.live.failing[claim] = 500;
    inbox.take(RtdbPut('/${requestId(0)}/req', stop));
    await rig.until(() async => rig.logged.isNotEmpty);
    expect(rig.logged.single, contains('is not served'));
    rig.live.failing.clear();
    await rig.until(() async {
      inbox.scan();
      return served.isNotEmpty;
    });
  });

  test('a beat shows the lanes and measures the clock', () async {
    final server = rig.serverWith({});
    server.current[.chat] = requestId(0);
    final beat = WorkerBeat(rig.parts, server);
    rig.live.serverTime += 9000;
    await beat.beat();
    final node = await rig.at('presence/workers/$rigWorker') as Json?;
    expect(node?['beat'], rig.ms + 9000);
    expect(node?['lanes'], {'chat': requestId(0)});
    expect(beat.skew, 9000);
    await beat.beat();
    expect(rig.logged, hasLength(1));
    rig.lesson.now += 3700;
    await beat.beat();
    expect(rig.logged, hasLength(2));
    await beat.leave();
    expect(await rig.at('presence/workers/$rigWorker'), isNull);
  });

  test('another device wakes the sync, and its own push does not', () async {
    var syncs = 0;
    Completer<void>? gate;
    final wake = LogWake('own', () async {
      syncs++;
      await gate?.future;
      if (syncs == 1) throw StateError('once');
    }, log: rig.log);
    Future<int> after(RtdbEvent event) async {
      wake.take(event);
      await pumpEventQueue();
      return syncs;
    }

    expect(await after(const RtdbConnected()), 0);
    expect(await after(const RtdbPut('/', {'phone': 1})), 0);
    expect(await after(const RtdbPut('/own/e1', 1)), 0);
    expect(await after(const RtdbPatch('/own', {'e1': 1})), 0);
    expect(await after(const RtdbPatch('/', {'own/e1': 1})), 0);
    expect(await after(const RtdbPatch('/phone', {'e1': 1})), 1);
    expect(rig.logged.single, contains('once'));
    expect(await after(const RtdbPatch('/', {'phone/e1': 1})), 2);
    expect(await after(const RtdbPut('/', null)), 3, reason: 'it was away');
    gate = Completer<void>();
    for (var at = 0; at < 5; at++) {
      await after(RtdbPut('/phone/e$at', 1));
    }
    expect(syncs, 4);
    gate.complete();
    await pumpEventQueue();
    expect(syncs, 5);
  });

  test('the jobs go on after a failure and end at once', () async {
    final background = Background(rig.log);
    var runs = 0;
    background
      ..every(const Duration(milliseconds: 1), 'work', () async {
        if (++runs == 1) throw StateError('x');
      })
      ..every(
        const Duration(hours: 1),
        'late',
        () async => fail('too early'),
        isLater: true,
      );
    await rig.until(() async => runs > 3);
    expect(rig.logged, ['WARNING work failed: StateError']);
    await background.stop();
    final before = runs;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(runs, before);
    expect(await background.pause(const Duration(hours: 1)), isFalse);
  });
}
