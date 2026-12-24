/// The code below the screens reports the steps it really takes to the wait
/// it runs in (`util/load_steps.dart`).
library;

import 'dart:typed_data';

import 'package:crdt_sync/crdt_sync.dart' show InMemoryCredentialStore;
import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/config/firebase_config.dart';
import 'package:tutor/focus/evidence_upload.dart';
import 'package:tutor/history/history.dart';
import 'package:tutor/home/remote_bits.dart';
import 'package:tutor/model/log_event.dart';
import 'package:tutor/progress/card_progress.dart';
import 'package:tutor/storage/kv_store.dart';
import 'package:tutor/sync/json_tree.dart';
import 'package:tutor/util/load_steps.dart';
import 'package:tutor/util/ulid.dart';

import '../model/samples.dart';
import '../support/fake_rtdb.dart';
import '../support/fake_stream.dart';
import '../support/services.dart';
import '../support/spy_track.dart';

const _a = '20261010-100000-aaaa';
const _b = '20261011-100000-bbbb';
const _root = 'tutor/v1-e2e';
const _t0 = 1791731346000;

Map<String, Object> _meta(String title) => {
  'title': title,
  'status': 'active',
  'created': 1,
  'rev': 1,
  'origin': 'seed',
};

FakeRtdb _dbOf(Map<String, Object?> nodes) {
  Object? root;
  for (final MapEntry(key: path, :value) in nodes.entries) {
    root = setAt(root, '$_root/$path', value);
  }
  return FakeRtdb()..root = root;
}

void main() {
  test('the app opens: its storage, then this device', () async {
    final track = SpyTrack(Steps.gate);
    await track.follow(
      () => TutorServices.open(
        const FirebaseConfig(
          apiKey: 'k',
          databaseUrl: 'https://db',
          syncUid: 'u',
          serverClientId: '',
        ),
        store: InMemoryCredentialStore(),
        kv: MemoryKv(),
      ),
    );
    expect(track.order, [LoadStep.store, LoadStep.device]);
  });

  test('Home names each step in the order of its list', () async {
    final db = _dbOf({
      'subjects/car': {'meta': _meta('Car')},
      'subjects/sea': {'meta': _meta('Sea')},
      'log/$testDev': {'x': 1},
    });
    final s = services(db, FakeStream());
    await s.events.record(
      const TaughtEvent(subject: 'car', card: 'eng', at: _t0),
    );
    final track = SpyTrack(Steps.home);
    await track.follow(s.home.load);
    expect(
      track.order.where(Steps.home.contains),
      Steps.home,
      reason: 'a step out of order would never light up',
    );
    expect(track.partsOf(LoadStep.subjects), [(0, 2), (1, 2)]);
    expect(track.partsOf(LoadStep.logPush), [(0, 1)]);
    expect(track.partsOf(LoadStep.logPull), [(0, 1)]);
    expect(track.isDone, isTrue);
  });

  test('the list of sessions counts the marks as they arrive', () async {
    final db = _dbOf({
      'session_index': {_a: indexRow, _b: indexRow},
    });
    final repo = HistoryRepo(db.client(), MemoryKv());
    final track = SpyTrack(Steps.sessions);
    await track.follow(() async {
      await repo.kept();
      await repo.load();
    });
    expect(track.order.first, LoadStep.keptSessions);
    expect(track.partsOf(LoadStep.sessionFlags), [(0, 2), (1, 2), (2, 2)]);
    expect(track.order.last, LoadStep.save);
  });

  test('marks made offline: one part each, no token step in between', () async {
    final db = _dbOf({})..offline = true;
    final repo = HistoryRepo(db.client(), MemoryKv());
    await repo.setArchived(_a, archived: true);
    await repo.setArchived(_b, archived: true);
    db.offline = false;
    final track = SpyTrack(Steps.sessions);
    expect(await track.follow(repo.flush), 2);
    expect(track.order, [LoadStep.sessionPush]);
    expect(track.partsOf(LoadStep.sessionPush), [(0, 0), (0, 2), (1, 2)]);
  });

  test('a transcript heard outside its wait still reports to it', () async {
    final db = _dbOf({
      'sessions/$_a': {'meta': sessionMeta},
    });
    final repo = HistoryRepo(db.client(), MemoryKv());
    final track = SpyTrack(Steps.transcript);
    final answers = track.run(
      () => keptThenLive(
        () => repo.keptTranscript(_a),
        () => repo.transcript(_a),
      ),
    );
    expect((await answers.toList()).single.live, isTrue);
    expect(track.order.first, LoadStep.keptSession);
    expect(track.order, contains(LoadStep.token));
    expect(track.order.last, LoadStep.save);
  });

  test('the numbers: the token, the download, the copy kept', () async {
    final track = SpyTrack(Steps.stats);
    await track.follow(() => fetchStats(_dbOf({}).client(), MemoryKv()));
    expect(track.order, Steps.stats);
  });

  test('one subject: downloaded, then saved', () async {
    final s = services(_dbOf({}), FakeStream());
    final track = SpyTrack(Steps.subject);
    await track.follow(() => s.catalog.fetch('car'));
    expect(track.order, Steps.subject);
  });

  test('the charts: subjects, answers, then what is due', () async {
    final s = services(_dbOf({}), FakeStream());
    final track = SpyTrack(Steps.charts);
    await track.follow(() => foldAll(s.events, s.catalog));
    expect(track.order, Steps.charts);
  });

  test('a picture goes up part by part', () async {
    final track = SpyTrack(Steps.evidence);
    final bytes = Uint8List(1500000)
      ..setAll(0, [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
    final ref = await track.follow(
      () => EvidenceUploader(
        client: _dbOf({}).client(),
        ulid: UlidGenerator(),
        downscale: (_, _) async => null,
      ).upload(bytes),
    );
    expect(track.partsOf(LoadStep.upload), [
      for (var n = 0; n < ref.chunks; n++) (n, ref.chunks),
    ]);
  });
}
