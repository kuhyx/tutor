import 'package:rtdb_relay_dart/rtdb_relay_pc.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/relay/claim.dart';
import 'package:tutor_server/src/relay/local_first.dart';

import 'relay_rig.dart';

const _session = '20261213-114150-5d95';
const _soon = Duration(milliseconds: 10);

Future<(RelayRig, LocalFirst)> _open({
  List<Duration> waits = const [_soon],
}) async {
  final rig = await RelayRig.open();
  final tree = LocalFirst(
    rig.tree.client,
    now: () => rig.lesson.now,
    log: rig.log,
    waits: waits,
  );
  addTearDown(tree.close);
  return (rig, tree);
}

void main() {
  test('which errors pass by themselves', () {
    for (final status in [null, 500, 503, 408, 429]) {
      expect(isPassing(RtdbError('x', status: status)), isTrue);
    }
    for (final status in [400, 401, 404]) {
      expect(isPassing(RtdbError('x', status: status)), isFalse);
    }
  });

  test('writes are kept without a database and sent when it is back', () async {
    final (rig, tree) = await _open();
    await tree.put('live', {'session': _session});
    expect(await rig.at('live'), {'session': _session});
    const meta = '$treeRoot/sessions/$_session/meta';
    final request = 'requests/${requestId(0)}';
    rig.live.broken.addAll([
      'PATCH $meta',
      'PUT $meta/busy',
      'DELETE $treeRoot/live',
      'PUT $treeRoot/$request',
    ]);
    await tree.patch('sessions/$_session/meta', {
      'busy': {'phase': 'thinking'},
    });
    expect(tree.isOffline, isTrue);
    rig.live.log.clear();
    final stored = await tree.put('$request/result', {
      'ok': true,
      'at': kServerTime,
    });
    await tree.delete('live');
    await tree.put(request, {
      'result': {'ok': true, 'at': 5},
    });
    expect(stored, {'ok': true, 'at': rig.ms});
    expect(tree.kept, ['sessions/$_session/meta/busy', 'live', request]);
    expect(rig.live.log, isNot(contains('PUT $treeRoot/$request/result')));
    await Future<void>.delayed(_soon * 5);
    expect(tree.isOffline, isTrue);

    rig.live.broken.clear();
    await rig.until(() async => !tree.isOffline);
    expect(tree.kept, isEmpty);
    expect(await rig.at('sessions/$_session/meta/busy'), {'phase': 'thinking'});
    expect(await rig.at('live'), isNull);
    expect(await rig.at('$request/result'), {'ok': true, 'at': 5});
  });

  test('a write that comes while its path is sent is sent too', () async {
    final (rig, tree) = await _open(waits: const [Duration(hours: 1)]);
    rig.live.broken.add('PUT $treeRoot/live');
    await tree.put('live', {'card': 'a'});
    rig.live.broken.clear();
    Future<Object?>? second;
    rig.live.before['PUT $treeRoot/live'] = () =>
        second = tree.put('live', {'card': 'b'});
    expect(await tree.flush(), isTrue);
    await second;
    expect(await rig.at('live'), {'card': 'b'});
  });

  test('what was read last is there without a database', () async {
    final (rig, tree) = await _open();
    await rig.tree.put('prefs/current_subject', 'dart');
    expect(await tree.get('prefs/current_subject'), 'dart');
    rig.live.broken.addAll([
      'GET $treeRoot/prefs/current_subject',
      'GET $treeRoot/prefs/other',
      'GET $treeRoot/live',
    ]);
    expect(await tree.get('prefs/current_subject'), 'dart');
    await expectLater(tree.get('prefs/other'), throwsA(isA<RtdbError>()));
    tree.mirror.put('live', {'card': 'a'});
    expect(await tree.get('live'), {'card': 'a'});
  });

  test('a conditional write stays a race in the database', () async {
    final (rig, tree) = await _open();
    final id = requestId(1);
    await rig.tree.put('requests/$id/req', rig.request('next', {}));
    final claim = Claim(tree, id, 'w', () => rig.lesson.now, log: rig.log);
    expect(await claim.take(), isTrue);
    expect(tree.mirror.at('requests/$id/claim/by'), 'w');
    expect((await tree.deleteIfMatch('requests/$id', 'nope')).ok, isFalse);
    expect(tree.mirror.at('requests/$id/claim/by'), 'w');
  });

  test('a local claim needs no database', () async {
    final (rig, tree) = await _open();
    final id = requestId(2);
    rig.live.broken.addAll([
      'GET $treeRoot/requests/$id/claim',
      'PUT $treeRoot/requests/$id/claim',
    ]);
    final claim = Claim(
      tree,
      id,
      'w',
      () => rig.lesson.now,
      log: rig.log,
      isLocal: true,
    );
    expect(await claim.take(), isTrue);
    expect(tree.mirror.at('requests/$id/claim/by'), 'w');
    rig.live.broken.clear();
  });

  test('closing sends what is kept', () async {
    final (rig, tree) = await _open(waits: const [Duration(hours: 1)]);
    rig.live.broken.add('PUT $treeRoot/live');
    await tree.put('live', {'card': 'a'});
    rig.live.broken.clear();
    await tree.close();
    expect(rig.live.at('$treeRoot/live'), isNotNull);
  });
}
