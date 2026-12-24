import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/model/request.dart';
import 'package:tutor/model/request_body.dart';
import 'package:tutor/relay/request_relay.dart';
import 'package:tutor/relay/request_runner.dart';
import 'package:tutor/sync/json_tree.dart';
import 'package:tutor/sync/rtdb_event.dart';
import 'package:tutor/util/load_steps.dart';
import 'package:tutor/util/ulid.dart';

import '../support/fake_rtdb.dart';
import '../support/fake_stream.dart';

const _dev = '0b6f2c1e-8f2a-4c1d-9e3b-7a5d4c3b2a10';

void main() {
  late FakeRtdb db;
  late FakeStream stream;
  late RequestRunner runner;

  setUp(() {
    db = FakeRtdb();
    stream = FakeStream();
    runner = RequestRunner(
      RequestRelay(
        client: db.client(),
        stream: stream,
        dev: _dev,
        ulid: UlidGenerator(),
      ),
    );
  });

  /// Delivers [event] for the latest request (over the shared listen).
  void toLatest(RtdbEvent event) {
    final reqs =
        getAt(db.root, 'tutor/v1-e2e/requests')! as Map<String, dynamic>;
    final rid = (reqs.keys.toList()..sort()).last;
    expect(stream.emit('tutor/v1-e2e/requests/$rid', event), isTrue);
  }

  test('run follows to done; busy while working', () async {
    expect(runner.busy, isFalse);
    expect(() => runner.retry(), throwsStateError);
    final done = runner.run(RequestBody.stop('20261012-170448-5b71'));
    await Future<void>.delayed(Duration.zero);
    expect(runner.busy, isTrue);
    toLatest(
      const RtdbPut('/claim', {
        'by': _dev,
        'lease_until': 1,
        'attempt': 1,
        'phase': 'thinking',
        'at': 1,
      }),
    );
    await Future<void>.delayed(Duration.zero);
    expect(runner.status.value, isA<RelayWorking>());
    expect(runner.busy, isTrue);
    toLatest(
      const RtdbPut('/result', {
        'ok': true,
        'at': 2,
        'data': <String, Object>{},
      }),
    );
    expect(await done, isA<RelayDone>());
    expect(runner.canRetry, isFalse);
    runner.clear();
    expect(runner.status.value, isNull);
    await runner.dispose();
  });

  test('the track follows the request, and the wait around it', () async {
    expect((runner.track, runner.rid), (null, null));
    final around = LoadTrack(Steps.plan);
    final done = around.run(
      () => runner.run(RequestBody.next('20261012-170448-5b71')),
    );
    final track = runner.track!;
    expect(track.steps, Steps.tutorRequest);
    expect(track.step, LoadStep.send);
    await Future<void>.delayed(Duration.zero);
    expect((track.step, around.step), (LoadStep.queue, LoadStep.queue));
    final reqs =
        getAt(db.root, 'tutor/v1-e2e/requests')! as Map<String, dynamic>;
    expect(runner.rid, reqs.keys.single);
    Future<void> phase(String name) async {
      toLatest(
        RtdbPut('/claim', {
          'by': _dev,
          'lease_until': 1,
          'attempt': 1,
          'phase': name,
          'at': 1,
        }),
      );
      await Future<void>.delayed(Duration.zero);
    }

    await phase('claimed');
    expect(track.step, LoadStep.claim);
    await phase('images'); // not planned: it joins the list
    expect(track.step, LoadStep.images);
    expect(track.total, Steps.tutorRequest.length + 1);
    await phase('not-a-phase-yet');
    expect(track.step, LoadStep.images);
    await phase('publishing');
    expect((track.step, track.remaining), (LoadStep.publish, 0));
    toLatest(
      const RtdbPut('/result', {
        'ok': true,
        'at': 2,
        'data': <String, Object>{},
      }),
    );
    await done;
    expect((track.isDone, around.isDone), (true, false));
    // The next request is a new wait.
    db.offline = true;
    await runner.run(RequestBody.stop('20261012-170448-5b71'));
    expect(runner.track, isNot(same(track)));
    expect(runner.track!.steps, Steps.request);
    await runner.dispose();
  });

  test('not sent -> retry re-PUTs the same rid', () async {
    db.offline = true;
    final first = await runner.run(RequestBody.next('20261012-170448-5b71'));
    expect(first, isA<RelayNotSent>());
    expect(runner.canRetry, isTrue);
    db.offline = false;
    final again = runner.retry();
    await Future<void>.delayed(Duration.zero);
    final rids = db.log.map((l) => l.split('/')[3]).toSet();
    expect(rids, hasLength(1));
    toLatest(
      const RtdbPut('/result', {
        'ok': false,
        'at': 2,
        'code': 'model_error',
        'error': 'x',
        'retry': true,
      }),
    );
    expect(await again, isA<RelayFailed>());
    expect(runner.canRetry, isTrue);
    final sentAt = db.log.length;
    final third = runner.retry();
    await Future<void>.delayed(Duration.zero);
    final reqs =
        getAt(db.root, 'tutor/v1-e2e/requests')! as Map<String, dynamic>;
    expect(reqs, hasLength(2), reason: 'retry:true -> a new rid');
    final sent = reqs.values
        .map((r) => ((r as Map)['req'] as Map)['sent_at'])
        .toSet();
    expect(sent, hasLength(1), reason: 'same sent_at');
    expect(db.log.length, greaterThan(sentAt));
    toLatest(
      const RtdbPut('/result', {
        'ok': true,
        'at': 3,
        'data': <String, Object>{},
      }),
    );
    expect(await third, isA<RelayDone>());
    await runner.dispose();
  });

  test('a newer run settles the older await', () async {
    final first = runner.run(RequestBody.stop('20261012-170448-5b71'));
    await Future<void>.delayed(Duration.zero);
    final second = runner.run(RequestBody.stop('20261012-170448-5b71'));
    expect(await first, isA<RelayQueued>());
    await runner.dispose();
    expect(await second, isA<RelayQueued>());
    expect(Phase.thinking.wire, 'thinking');
  });
}
