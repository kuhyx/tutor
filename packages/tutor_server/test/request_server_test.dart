import 'dart:async';
import 'dart:io';

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart' show RtdbError;
import 'package:test/test.dart';
import 'package:tutor_server/src/relay/claim.dart';
import 'package:tutor_server/src/relay/request.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/session.dart';
import 'package:tutor_server/src/store.dart';

import 'relay_rig.dart';

const _session = '20261003-100000-ab12';
const _busy = 'sessions/$_session/meta/busy';
const Map<String, Object?> _stop = {'session': _session};

void main() {
  late RelayRig rig;
  setUp(() async => rig = await RelayRig.open());

  Future<Json?> serve(
    Map<String, RequestHandler> handlers,
    Json request, {
    int number = 0,
  }) async {
    final id = requestId(number);
    await rig.tree.put('requests/$id/req', request);
    return await rig
        .serverWith(handlers)
        .serve(id, request, requestKinds[request['kind']]?.$1 ?? .chat);
  }

  test('a request runs between two syncs and is answered', () async {
    final order = <String>[];
    final server = rig.serverWith(
      {
        'session_resume': (context) async {
          order.add('run ${rig.parts.serving.claim?.request}');
          await rig.until(() async => await rig.at(_busy) != null);
          expect(await rig.at(_busy), containsPair('phase', 'claimed'));
          context.claim.phase = .thinking;
          return {'session': context.body['session']};
        },
      },
      sync: () async => order.add('sync'),
      poke: () => order.add('poke'),
      beforeResume: (session) async => order.add('before $session'),
    );
    final request = rig.request('session_resume', {
      'session': _session,
      'device': 'phone',
    });
    await rig.tree.put('requests/${requestId(0)}/req', request);
    final result = await server.serve(requestId(0), request, .chat);
    expect(result, {
      'ok': true,
      'data': {'session': _session},
    });
    expect(order, [
      'sync',
      'before $_session',
      'run ${requestId(0)}',
      'sync',
      'poke',
    ]);
    expect(await rig.at('requests/${requestId(0)}/result'), {
      ...result!,
      'at': rig.ms,
    });
    expect(await rig.at(_busy), isNull);
    expect(rig.parts.serving.claim, isNull);
    expect(server.current, isEmpty);
    expect(rig.done[requestId(0)], containsPair('kind', 'session_resume'));
    expect(rig.done.deviceOf(requestId(0)), rigPhone);
    expect(rig.logged, isEmpty);
  });

  test('a finished request is answered again and never runs again', () async {
    var runs = 0;
    final handlers = <String, RequestHandler>{
      'stop': (_) async => {'runs': ++runs},
    };
    final request = rig.request('stop', _stop);
    final first = await serve(handlers, request);
    await rig.tree.delete('requests/${requestId(0)}');
    expect(await serve(handlers, request), first);
    expect(runs, 1);
    expect(
      await rig.at('requests/${requestId(0)}/result'),
      containsPair('ok', true),
    );
    expect(await rig.at('requests/${requestId(0)}/claim'), isNull);
  });

  test('errors become results, and a bug says only its type', () async {
    Future<Json?> failing(Exception error, int number) => serve(
      {'stop': (_) async => throw error},
      rig.request('stop', _stop),
      number: number,
    );
    expect(
      await failing(const RequestError(.notLive, 'continue it first'), 0),
      allOf(containsPair('code', 'not_live'), containsPair('retry', false)),
    );
    expect(rig.logged.single, isNot(contains('#0')));
    expect(
      await failing(const SessionError('cli died'), 1),
      allOf(containsPair('code', 'model_error'), containsPair('retry', true)),
    );
    expect(
      await failing(const FileSystemException('secret'), 2),
      containsPair('error', 'worker error: FileSystemException'),
    );
    expect(rig.logged.last, allOf(contains('secret'), contains('#0')));
    expect(await rig.at(_busy), isNull);
  });

  test('a bad request is refused and recorded', () async {
    final result = await serve({}, rig.request('bogus', {}));
    expect(result, containsPair('code', 'bad_request'));
    expect(rig.done[requestId(0)], containsPair('kind', 'bogus'));
    expect(
      await serve({}, rig.request('stop', {'session': '../x'}), number: 1),
      containsPair('code', 'bad_request'),
    );
  });

  test('the lease of another worker holds, and there is an end', () async {
    final request = rig.request('stop', _stop);
    final claim = 'requests/${requestId(0)}/claim';
    await rig.tree.put(claim, {
      'by': 'other',
      'lease_until': rig.ms + 60000,
      'attempt': 1,
    });
    expect(await serve({}, request), isNull);
    expect(rig.done[requestId(0)], isNull);
    await rig.tree.put(claim, {
      'by': 'other',
      'lease_until': 0,
      'attempt': maxAttempts,
    });
    expect(await serve({}, request), containsPair('code', 'gave_up'));
  });

  test('a publish that fails does not take the answer away', () async {
    rig.live.failing['PUT $treeRoot/stats'] = 503;
    final result = await serve({
      'stop': (_) async => {},
    }, rig.request('stop', _stop));
    expect(result, {'ok': true, 'data': <String, Object?>{}});
    expect(rig.logged.single, contains('was not published'));
  });

  test('an answer that cannot be written is for a later scan', () async {
    rig.live.failing['PUT $treeRoot/requests/${requestId(0)}/result'] = 500;
    await expectLater(
      serve({}, rig.request('bogus', {})),
      throwsA(isA<RtdbError>()),
    );
    expect(rig.done[requestId(0)], isNotNull);
  });

  test('busy that could not be taken away goes later', () async {
    final gate = Completer<void>();
    final server = rig.serverWith({
      'stop': (_) async {
        await rig.until(() async => await rig.at(_busy) != null);
        rig.live.failing['PATCH $treeRoot/sessions/$_session/meta'] = 503;
        return {};
      },
      'subject_finish': (_) async {
        await gate.future;
        return {};
      },
    });
    final stop = rig.request('stop', _stop);
    await rig.tree.put('requests/${requestId(0)}/req', stop);
    expect(
      await server.serve(requestId(0), stop, .chat),
      containsPair('ok', true),
    );
    expect(server.staleBusy, {_session});
    await server.sweepBusy();
    expect(server.staleBusy, {_session}, reason: 'the database still fails');
    rig.live.failing.clear();

    final finish = rig.request('subject_finish', {
      'subject': 'pairing',
      'choice': 'go_deeper',
    });
    await rig.tree.put('requests/${requestId(1)}/req', finish);
    final building = server.serve(requestId(1), finish, .build);
    await rig.until(() async => server.current.isNotEmpty);
    await server.sweepBusy();
    expect(server.staleBusy, {_session}, reason: 'a request is served');
    gate.complete();
    await building;
    await server.sweepBusy();
    expect(server.staleBusy, isEmpty);
    expect(await rig.at(_busy), isNull);
  });

  test('a request of the page of this PC needs no free claim', () async {
    final server = rig.serverWith({'stop': (_) async => {}});
    server.local.add(requestId(0));
    final request = rig.request('stop', _stop);
    expect(
      await server.serve(requestId(0), request, .chat),
      containsPair('ok', true),
    );
    expect(server.local, isEmpty);
    expect(File('${rig.home.path}/done.jsonl').existsSync(), isTrue);
  });

  test('the times of the learner', () async {
    final seen = <(double, double)>[];
    Future<void> sent(int number, int? at) => serve(
      {
        'stop': (context) async {
          seen.add((context.learnerTime, context.activeAt));
          return {};
        },
      },
      rig.request('stop', _stop, sentAt: at),
      number: number,
    );
    final now = rig.lesson.now;
    await sent(0, null);
    await sent(1, rig.ms - 100000);
    await sent(2, rig.ms - 7200000);
    await sent(3, rig.ms + 50000);
    expect(seen, [
      (now, now),
      (now - 100, now - 100),
      (now, now - 7200),
      (now, now),
    ]);
  });
}
