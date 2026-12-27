// What a host app hears about one subject (`watchSubject`).
import 'package:crdt_sync_flutter/testing/fake_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/sync/json_tree.dart';
import 'package:tutor/sync/rtdb_client.dart';
import 'package:tutor/sync/rtdb_event.dart';
import 'package:tutor/tutor.dart';

import '../support/fake_rtdb.dart';
import '../support/fake_stream.dart';
import '../support/services.dart';

const _config = RelayFirebaseConfig(
  apiKey: 'k',
  databaseUrl: 'https://fake',
  syncUid: 'right',
  serverClientId: 'client',
);
const _root = 'tutor/v1-e2e';

Map<String, dynamic> _subject(List<String> statuses, {String? status}) => {
  'meta': {
    'title': 'gpu-mvs',
    'goal': 'g',
    'status': status ?? 'active',
    'created': 1,
    'rev': 1,
    'origin': 'generated',
  },
  'plan': {
    'rev': 1,
    'status': 'approved',
    'modules': [
      for (final (i, s) in statuses.indexed)
        {'id': 'm$i', 'title': 'M$i', 'status': s, 'order': i},
    ],
  },
};

/// A signed-in tutor whose database holds one subject, and what a host hears.
class _Rig {
  final db = FakeRtdb();
  final stream = FakeStream();
  final heard = <SubjectProgress>[];
  late final TutorServices s = services(db, stream);
  bool ended = false;

  void put(Map<String, dynamic>? subject) =>
      db.root = setAt(db.root, '$_root/subjects/mvs', subject);

  Future<void> signIn() =>
      s.auth.signInWithGoogle(tokenFetcher: () async => 'g');

  Future<void> listen({Future<TutorServices> Function()? open}) async {
    final sub = watchSubject(
      config: _config,
      subject: 'mvs',
      open: open ?? () async => s,
    ).listen(heard.add, onDone: () => ended = true);
    addTearDown(sub.cancel);
    await pumpEventQueue();
  }

  Future<void> catalogMoves(int rev) async {
    stream.emit('$_root/rev', RtdbPut('/', {'catalog': rev}));
    await pumpEventQueue();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('tells the learned modules now and after each change', () async {
    final r = _Rig()..put(_subject(['mastered', 'ready', 'locked']));
    await r.signIn();
    await r.listen();
    const one = SubjectProgress(learned: 1, modules: 3, done: false);
    expect(r.heard, [one]);
    expect('${r.heard.single}', '1 of 3 modules');
    expect(r.heard.single.hashCode, one.hashCode);

    await r.catalogMoves(1); // the first value is what the read above saw
    r.put(_subject(['mastered', 'mastered', 'mastered'], status: 'completed'));
    await r.catalogMoves(2);
    expect(r.heard, [
      one,
      const SubjectProgress(learned: 3, modules: 3, done: true),
    ]);
    expect('${r.heard.last}', '3 of 3 modules, done');
    expect(r.ended, isFalse);
  });

  test('closes its connection when the host stops listening', () async {
    final r = _Rig()..put(_subject(['ready']));
    await r.signIn();
    final sub = watchSubject(
      config: _config,
      subject: 'mvs',
      open: () async => r.s,
    ).listen(r.heard.add);
    await pumpEventQueue();
    expect(r.stream.openPaths, ['$_root/rev']);
    await sub.cancel();
    expect(r.stream.openPaths, isEmpty);
  });

  test('a subject still without a plan has no module', () async {
    final r = _Rig()..put(_subject([])..remove('plan'));
    await r.signIn();
    await r.listen();
    expect(r.heard, [
      const SubjectProgress(learned: 0, modules: 0, done: false),
    ]);
  });

  test('says nothing of a subject that is not there', () async {
    final r = _Rig()..put(null);
    await r.signIn();
    await r.listen();
    await r.catalogMoves(1);
    await r.catalogMoves(2);
    expect(r.heard, isEmpty);
    expect(r.ended, isFalse);
  });

  test('offline it gives what this device read last', () async {
    final r = _Rig()..put(_subject(['mastered', 'ready']));
    await r.signIn();
    await r.s.catalog.fetch('mvs');
    r.db.offline = true;
    await r.listen();
    expect(r.heard, [
      const SubjectProgress(learned: 1, modules: 2, done: false),
    ]);
  });

  test('ends at once with no session: it never asks for one', () async {
    final r = _Rig()..put(_subject(['mastered']));
    await r.listen();
    expect(r.heard, isEmpty);
    expect(r.ended, isTrue);
    expect(r.db.log, isEmpty);
  });

  test('ends at once while the key of this device is locked', () async {
    installFakeSecureStorage();
    final r = _Rig()..put(_subject(['mastered']));
    final locked = services(
      r.db,
      r.stream,
      client: RtdbClient(
        databaseUrl: 'https://fake',
        idToken: () async => 'tok',
        httpClient: r.db.client().httpClient,
        namespace: '',
        sealRequired: true,
      ),
    );
    await locked.auth.signInWithGoogle(tokenFetcher: () async => 'g');
    await r.listen(open: () async => locked);
    expect(r.heard, isEmpty);
    expect(r.ended, isTrue);
  });

  test('ends quietly when the tutor cannot open', () async {
    final r = _Rig();
    await r.listen(open: () => throw StateError('no store'));
    expect(r.heard, isEmpty);
    expect(r.ended, isTrue);
  });
}
