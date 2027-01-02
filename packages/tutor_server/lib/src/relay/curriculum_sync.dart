/// Brings the curriculum and its copy in the database up to date.
///
/// It runs around each request, each minute, and at once when another device
/// writes. Cards are written later, by the [BuildQueue].
library;

import 'dart:convert';
import 'dart:io';

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/advance.dart';
import 'package:tutor_server/src/carry.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/leftover.dart';
import 'package:tutor_server/src/merge_map.dart';
import 'package:tutor_server/src/one_by_one.dart';
import 'package:tutor_server/src/outage_retry.dart';

import 'package:tutor_server/src/relay/build_queue.dart';
import 'package:tutor_server/src/relay/log_mirror.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/relay/tree.dart';
import 'package:tutor_server/src/review_credit.dart';
import 'package:tutor_server/src/subject_store.dart';
import 'package:tutor_server/src/theory_phase.dart';
import 'package:tutor_server/src/unit_credit.dart';

const _pick = 'prefs/current_subject';
const _day = 86400;

/// In this order: who sees the new number in `meta` finds the rest there.
const _parts = ['plan', 'cards', 'concepts', 'meta'];

/// The sync of one worker.
class CurriculumSync {
  /// Writes to the log and the database of [_relay], and pays with [credit].
  new(
    this._relay, {
    required this.credit,
    required this.queue,
    required this.retry,
  });

  final RelayParts _relay;

  /// Pays the minutes of the reviews, and those that no card filled.
  final UnitCredit credit;

  /// The cards to write.
  final BuildQueue queue;

  /// Finds what an outage failed.
  final OutageRetry retry;

  late final LogMirror _log = LogMirror(_tree, _all, _relay.worker);
  late final _leftover = Leftover(_relay.engine.store, warn: _all.warn);
  final _syncing = OneByOne();
  final Map<String, int> _revs = {}; // by subject; -1: not in the database
  final Map<(String subject, String part), String> _sent = {};
  int _catalog = 0;

  Tree get _tree => _relay.tree;
  Curriculum get _all => _relay.engine.all;

  /// Learns what the database has, and then syncs once.
  Future<void> startup() async {
    _catalog = switch (await _tree.get('rev/catalog')) {
      final int rev => rev,
      _ => 0,
    };
    await _log.startup();
    // After a merge the files of an archived subject are gone.
    final known = {
      ..._all.subjects.subjects(withArchived: true),
      ..._all.archived(),
    };
    for (final subject in known) {
      _revs[subject] = switch (await _tree.get('subjects/$subject/meta/rev')) {
        final int rev => rev,
        _ => -1,
      };
    }
    await repoint();
    await sync();
  }

  /// Lets the start page show the subject that took in the one it shows.
  ///
  /// Only when that one has no files and the other is not archived. Gives
  /// whether it changed.
  Future<bool> repoint() async {
    final pick = await _tree.get(_pick);
    if (pick is! String || !isSlug(pick)) return false;
    if (_all.subjects.meta(pick) != null) return false;
    final into = MergeMap(_all.state.root).resolve(pick);
    if (into == pick ||
        _all.subjects.meta(into) == null ||
        _all.archived().contains(into)) {
      return false;
    }
    await _tree.put(_pick, into);
    return true;
  }

  /// Writes what changed of [subject]; whether there was anything.
  ///
  /// The plan says what the guard lets him learn now. That changes without a
  /// new `rev`, and then only the plan is written.
  Future<bool> publish(String subject) async {
    final folder = _all.subjects.folder(subject).path;
    final parts = {
      for (final part in _parts) part: readJson(File('$folder/$part.json')),
    };
    final last = _revs[subject] ?? -1;
    final rev = switch (parts['meta']) {
      {'rev': final int rev} => rev,
      _ => null,
    };
    if (rev == null || rev < last) return false;
    parts['cards'] ??= <String, Object?>{};
    parts['concepts'] ??= <Object?>[];
    if (parts['plan'] case final Map<String, Object?> plan) {
      parts['plan'] = _all.phase.overlay(subject, plan);
    }
    if (rev == last) {
      return gatedSubjects.contains(subject) &&
          await _put(subject, 'plan', parts['plan']);
    }
    for (final MapEntry(key: part, :value) in parts.entries) {
      await _put(subject, part, value);
    }
    _revs[subject] = rev;
    return true;
  }

  /// Writes [part] unless the database has it; whether it was written.
  Future<bool> _put(String subject, String part, Object? value) async {
    final text = jsonEncode(value);
    if (_sent[(subject, part)] == text) return false;
    await _tree.put('subjects/$subject/$part', value);
    _sent[(subject, part)] = text;
    return true;
  }

  /// Takes an archived subject out of the database; whether it was there.
  Future<bool> _remove(String subject) async {
    if ((_revs[subject] ?? -1) < 0) return false;
    await _tree.delete('subjects/$subject');
    forget(subject);
    return true;
  }

  /// Writes all of [subject] the next time, whatever its `rev` is.
  void forget(String subject) {
    _revs.remove(subject);
    _sent.removeWhere((key, _) => key.$1 == subject);
  }

  /// Does all of it once. A failure goes to the log: the next sync tries again.
  Future<void> sync() => _syncing.run(() async {
    try {
      await _sync();
    } on Object catch (error) {
      _relay.log('WARNING', 'curriculum sync failed: ${describeError(error)}');
    }
  });

  Future<void> _sync() async {
    await _log.pull();
    retry.modules(_relay.now()).forEach(queue.forgive);
    for (final plan in retry.plans(_relay.now())) {
      queue
        ..forgive(plan)
        ..add(plan);
    }
    final toMake = advanceAll(_all.subjects, _all.fold()).generate;
    await _publishAll();
    await _log.push();
    toMake.forEach(queue.add);
    await _pay();
  }

  Future<void> _publishAll() async {
    var hasNews = false;
    for (final subject in _all.subjects.subjects()) {
      if (await publish(subject)) hasNews = true;
    }
    var hasFewer = false;
    for (final subject in _all.archived().toList()..sort()) {
      if (await _remove(subject)) hasFewer = true;
    }
    if (hasNews || hasFewer) {
      await _tree.patch('rev', {'catalog': ++_catalog});
    }
    if (hasFewer) await repoint();
  }

  /// Yesterday's late reviews may raise what today may take over, so that comes
  /// last.
  Future<void> _pay() async {
    final paid = await payReviews(_all, credit, now: _relay.now());
    // The start page shows the minutes now, not in five minutes.
    if (paid.isNotEmpty) await _relay.publisher.stats();
    final now = _relay.now();
    await _leftover.pay(
      credit.ledger,
      now: now,
      days: [
        for (final day in [now - _day, now])
          localDay(day).day.replaceAll('-', ''),
      ],
    );
    await spendCarry(credit.ledger, _relay.now());
  }
}
