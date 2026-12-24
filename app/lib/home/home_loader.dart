/// What Home shows: subjects, due-review count, today's counters, and
/// whether this client may talk to this database at all (schema gate).
///
/// The catalog (`subjects/{s}`) is fetched only when `rev.catalog` moved
/// (DOCS-contract §9) and cached, so Home and the review count work offline.
library;

import 'dart:convert';
import 'dart:developer';

import 'package:tutor/home/catalog.dart';
import 'package:tutor/home/home_snapshot.dart';
import 'package:tutor/home/remote_bits.dart';
import 'package:tutor/log/event_log.dart';
import 'package:tutor/log/fsrs_fold.dart';
import 'package:tutor/model/card.dart';
import 'package:tutor/model/ids.dart';
import 'package:tutor/model/json.dart';
import 'package:tutor/model/root.dart';
import 'package:tutor/model/stats.dart';
import 'package:tutor/model/subject.dart';
import 'package:tutor/progress/card_progress.dart';
import 'package:tutor/progress/session_work.dart';
import 'package:tutor/storage/kv_store.dart';
import 'package:tutor/sync/put_outbox.dart';
import 'package:tutor/sync/rtdb_client.dart';
import 'package:tutor/util/load_steps.dart';

export 'package:tutor/home/home_snapshot.dart';

/// Schema version this client understands (DOCS-contract §3 `meta`).
const kSchema = 1;

/// This client's version for `min_client`.
const kClientVersion = 2;

/// Thrown when the database's schema is newer than this client.
class UnsupportedSchema implements Exception {
  /// Creates the error.
  const new(this.meta);

  /// What the database announced.
  final SchemaMeta meta;

  @override
  String toString() =>
      'This app is too old for the tutor data (schema ${meta.schema}, '
      'needs client ${meta.minClient}). Update the app.';
}

const String _cacheKey = kCatalogCacheKey;
const _currentKey = 'home.current_subject';

/// Loads [HomeSnapshot]s.
class HomeLoader {
  /// Creates the loader.
  new({
    required this.client,
    required this.kv,
    required this.events,
    this.flushMore,
    this.outbox,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// REST client.
  final RtdbClient client;

  /// Catalog cache.
  final KvStore kv;

  /// Event log (flushed and pulled on every load).
  final EventLog events;

  /// Other offline queues pushed with the log (History's archive flags).
  final Future<Object?> Function()? flushMore;

  /// Client writes made on this install (the picked subject among them),
  /// pushed with the log; a queued pick wins over the database's.
  final PutOutbox? outbox;
  final DateTime Function() _now;

  /// Loads Home. Throws [UnsupportedSchema]; network failures fall back
  /// to the cached catalog (and rethrow only when there is none).
  Future<HomeSnapshot> load() async {
    Json catalog;
    Today? today;
    String? current;
    Live? live;
    var offline = false;
    final track = LoadTrack.current;
    try {
      track?.at(LoadStep.meta);
      final meta = await client.get(Paths.meta);
      if (meta != null) {
        final m = SchemaMeta.fromJson(asJson(meta, 'meta'));
        if (!m.allows(knownSchema: kSchema, clientVersion: kClientVersion)) {
          throw UnsupportedSchema(m);
        }
      }
      catalog = await _catalog();
      track?.at(LoadStep.stats);
      // All of `stats`, kept for Progress too (prefetched on every sync,
      // so it opens offline even if it was never opened online).
      final st = await client.get(Paths.stats);
      await keepNode(kv, kStatsCacheKey, st);
      final t = st is Map ? st['today'] : null;
      today = t == null ? null : Today.fromJson(asJson(t, 'today'));
      await keepNode(kv, kTodayCacheKey, t);
      track?.at(LoadStep.prefs);
      final p = await client.get(Paths.prefs);
      current = p == null ? null : Prefs.fromJson(asJson(p)).currentSubject;
      await (current == null
          ? kv.remove(_currentKey)
          : kv.set(_currentKey, current));
      track?.at(LoadStep.live);
      final l = await client.get(Paths.live);
      live = l == null ? null : Live.fromJson(asJson(l, 'live'));
    } on RtdbError catch (error) {
      final cached = await kv.get(_cacheKey);
      if (cached == null) rethrow;
      log('database unreachable; Home from cache', level: 900, error: error);
      catalog = asJson(jsonDecode(cached));
      current = await kv.get(_currentKey);
      today = await keptToday(kv);
      offline = true;
    }
    if (await outbox?.pendingAt(currentSubjectPath) case final String pick) {
      current = pick;
    }
    await _syncLog(offline: offline);
    final snap = await _build(
      asJson(catalog['subjects'] ?? <String, dynamic>{}),
      today,
      offline,
    );
    return HomeSnapshot(
      subjects: snap.subjects,
      due: snap.due,
      offline: offline,
      today: today,
      currentSubject: current,
      live: live,
      toReview: snap.toReview,
      cardTally: snap.cardTally,
      work: snap.work,
      dueBySubject: snap.dueBySubject,
      dueByModule: snap.dueByModule,
      retainedDue: snap.retainedDue,
    );
  }

  Future<Json> _catalog() async {
    final track = LoadTrack.current?..at(LoadStep.revision);
    final revRaw = await client.get(Paths.rev);
    final rev = revRaw == null ? 0 : Revs.fromJson(asJson(revRaw)).catalog;
    track?.at(LoadStep.keptSubjects);
    final cachedRaw = await kv.get(_cacheKey);
    if (cachedRaw != null) {
      final cached = asJson(jsonDecode(cachedRaw));
      if (cached['rev'] == rev) return cached;
    }
    final subjects = <String, dynamic>{};
    track?.at(LoadStep.subjectList);
    final ids = (await client.keys(Paths.subjects)).where(isSlug).toList();
    for (final (i, id) in ids.indexed) {
      track?.at(LoadStep.subjects, part: i, of: ids.length);
      subjects[id] = await client.get(Paths.subject(id));
    }
    final catalog = {'rev': rev, 'subjects': subjects};
    await kv.set(_cacheKey, jsonEncode(catalog));
    return catalog;
  }

  Future<void> _syncLog({required bool offline}) async {
    if (offline) return;
    try {
      LoadTrack.current?.at(LoadStep.unsent);
      // First: it never throws, so a log failure cannot hold it back.
      await flushMore?.call();
      await outbox?.flush();
      await events.flush();
      await events.pull();
    } on Object catch (error) {
      // `on Object`: a half-synced log is fine (it resumes next time); the
      // due count then comes from what is local.
      log(
        'event log sync failed; using local events',
        level: 900,
        error: error,
      );
    }
  }

  Future<HomeSnapshot> _build(Json subjects, Today? today, bool offline) async {
    final entries = <SubjectEntry>[];
    final cards = <String, CardInfo>{};
    for (final MapEntry(key: id, value: raw) in subjects.entries) {
      final s = asJson(raw, id);
      final meta = objOr(s, 'meta');
      if (meta == null) continue; // being created
      entries.add(
        SubjectEntry(id, SubjectMeta.fromJson(meta), parseSubject(id, s)),
      );
      for (final MapEntry(key: cid, value: c) in mapOf(
        s,
        'cards',
        (v) => v,
      ).entries) {
        final card = StudyCard.fromJson(c);
        cards['$id/$cid'] = CardInfo(rev: card.rev, suspended: card.suspended);
      }
    }
    entries.sort((a, b) => a.meta.title.compareTo(b.meta.title));
    final all = await events.all();
    LoadTrack.current?.at(LoadStep.replay);
    final folded = fold(all, cards);
    final now = _now().toUtc();
    final retained = {
      for (final e in entries)
        if (e.meta.retained) e.id,
    };
    final queue = reviewQueue(folded, cards, now, retained: retained);
    // One fold per subject feeds the review button, the tally and the
    // badge's module sheet.
    final progress = {
      for (final e in entries)
        if (e.data case final d?) e.id: (d, subjectProgress(d, folded, now)),
    };
    return HomeSnapshot(
      subjects: entries,
      due: queue.length,
      dueBySubject: dueBySubject(queue),
      offline: offline,
      today: today,
      toReview: {
        for (final MapEntry(key: id, value: (d, p)) in progress.entries)
          id: ?moduleToReview(d, p),
      },
      cardTally: {
        for (final MapEntry(key: id, value: (_, p)) in progress.entries)
          id: p.total,
      },
      work: {
        for (final MapEntry(key: id, value: (d, p)) in progress.entries)
          id: sessionWork(d, p.total),
      },
      dueByModule: {
        for (final MapEntry(key: id, value: (_, p)) in progress.entries)
          id: {
            for (final MapEntry(key: m, value: t) in p.modules.entries)
              if (t.due > 0) m: t.due,
          },
      },
      retainedDue: queue
          .where((d) => retained.contains(subjectOf(d.key)))
          .length,
    );
  }
}
