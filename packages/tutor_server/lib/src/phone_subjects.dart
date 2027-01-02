/// Merges one set of changes that a phone made to a subject into the files of
/// this PC.
///
/// Three-way by hash: a part that changed only on the phone is taken. One that
/// changed on both sides stays as the PC has it, and the whole set goes aside
/// into `subjects/{subject}/conflicts/`, with a report. New cards, modules and
/// concepts are added. `phone_subjects.json` has the answer to each set that
/// was taken and, for each device, what was taken last: a later set with an
/// older `base` does not clash with the phone's own earlier change then.
library;

import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/feedback_log.dart';
import 'package:tutor_server/src/phone_hash.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';

Json _mapOr(Object? value) => value is Json ? value : {};

/// One set on its way in.
class _Merge {
  new(this.sent);

  /// The hash of what this device last had taken, by item.
  final Json sent;
  final conflicts = <String>[];

  /// Whether the [item] of the phone replaces the one that is [here].
  bool takes(
    String item,
    Json change, {
    required String here,
    required String phone,
  }) {
    final base = pythonTruthOf(change['base']) ? change['base'] : hashOfNone;
    final before = sent[item];
    sent[item] = phone;
    if (here == phone) return false;
    if (here == base || here == before) return true;
    if (phone != base) conflicts.add(item);
    return false;
  }

  /// The plan to write, and whether it is the phone's.
  (Plan?, bool isWhole) plan(Json change, Plan? here) {
    final raw = change['plan'];
    if (raw is! Json) throw bad('the plan is no object');
    final theirs = Plan.fromJson(raw);
    final (mine, phone) = (planHash(here), planHash(theirs));
    if (takes('plan', change, here: mine, phone: phone)) {
      if (here != null) {
        theirs.modules.forEach(_keepState(here));
        theirs.rev = max(theirs.rev, here.rev + 1);
      }
      return (theirs, true);
    }
    if (here == null || mine == phone || !conflicts.contains('plan')) {
      return (null, false);
    }
    final added = [
      for (final module in theirs.modules)
        if (here.module(module.id) == null) module,
    ];
    if (added.isEmpty) return (null, false);
    here
      ..modules = [...here.modules, ...added]
      ..rev += 1;
    return (here, false);
  }

  /// How far a module is stays as this PC has it.
  static void Function(Module) _keepState(Plan here) => (theirs) {
    if (here.module(theirs.id) case final mine?) {
      theirs
        ..status = mine.status
        ..recall = mine.recall
        ..cards = mine.cards
        ..waiting = mine.waiting
        ..error = mine.error
        ..errorKind = mine.errorKind
        ..isPregenerated = mine.isPregenerated;
    }
  };

  /// Puts the phone's [changes] into [cards]; whether any moved.
  bool cards(
    Json changes,
    Map<String, CardRecord> cards,
    void Function(String) warn,
  ) {
    var isMoved = false;
    for (final id in changes.keys.toList()..sort(compareByCodePoint)) {
      final CardRecord? theirs;
      final String mine;
      final String phone;
      final Json change;
      final here = cards[id];
      try {
        if (!isSlug(id)) throw bad('bad card id');
        change = switch (changes[id]) {
          final Json change => change,
          _ => throw bad('the change is no object'),
        };
        theirs = switch (change['card']) {
          null => null,
          final Json raw => CardRecord.fromJson(raw),
          _ => throw bad('the card is no object'),
        };
        mine = cardHash(here);
        phone = cardHash(theirs);
      } on RequestError catch (error) {
        warn(
          'phone card ${reprOf(id)} is not usable, set aside: '
          '${error.message}',
        );
        conflicts.add('card:$id');
        continue;
      }
      if (!takes('card:$id', change, here: mine, phone: phone)) {
        continue;
      }
      isMoved = true;
      if (theirs == null) {
        cards.remove(id);
      } else {
        cards[id] = theirs
          ..rev = max(theirs.rev, here == null ? 1 : here.rev + 1);
      }
    }
    return isMoved;
  }
}

/// [mine] with the new concepts of the phone; null when there are none.
List<Json>? _concepts(Object? theirs, List<Json> mine) {
  final known = {for (final one in mine) casefold(pythonStrOf(one['name']))};
  final added = [
    if (theirs is List<Object?>)
      for (final one in theirs.whereType<Json>())
        if (casefold(textOr(one['name'])) case final name
            when name.isNotEmpty && known.add(name))
          one,
  ];
  return added.isEmpty ? null : [...mine, ...added];
}

/// Takes the status of the phone where it cannot undo a choice made on the PC.
///
/// The phone sends no base for its meta, and the PC can change a status alone:
/// so it goes only forward, and a subject that is only reviewed stays so.
void _takeStatus(Meta meta, Meta theirs) {
  final isForward = const {
    SubjectStatus.drafting,
    SubjectStatus.draft,
    SubjectStatus.failed,
  }.contains(meta.status);
  final isEnd =
      meta.status == SubjectStatus.active &&
      theirs.status == SubjectStatus.completed;
  if (!isForward && !isEnd) return;
  meta
    ..status = theirs.status
    ..error = theirs.error
    ..errorKind = theirs.errorKind;
}

/// Takes the changes of the phones to the subjects of [store].
class PhoneSubjects {
  /// A conflict is told in [reports].
  const new(this.store, this.reports);

  /// Has the subjects.
  final SubjectStore store;

  /// Where he reads what clashed.
  final FeedbackLog reports;

  File get _stateFile => File('${store.root.path}/phone_subjects.json');

  /// Merges the set [id] of [device] once, at [at] ms; gives the answer to it.
  Json take(String subject, String device, String id, Object? sent, int at) {
    final state = _mapOr(readJson(_stateFile));
    final done = (state['taken'] ??= <String, Object?>{}) as Json;
    if (done[id] case final Json answer) return {...answer};
    final seen = (state['sent'] ??= <String, Object?>{}) as Json;
    final merge = _Merge({..._mapOr(seen['$device/$subject'])});
    var rev = 0;
    try {
      rev = _apply(subject, _mapOr(sent), merge);
    } on RequestError catch (error) {
      store.warn('phone change $id of $subject set aside: ${error.message}');
      merge.conflicts.add('subject');
    }
    if (merge.conflicts.isNotEmpty) _report(subject, id, sent, merge.conflicts);
    seen['$device/$subject'] = merge.sent;
    final answer = {
      'rev': rev,
      'conflict': merge.conflicts.isNotEmpty,
      'at': at,
    };
    done[id] = answer;
    writeJson(_stateFile, state);
    return {...answer};
  }

  /// Merges [sent] into [subject]; gives the rev of it after that.
  int _apply(String subject, Json sent, _Merge merge) {
    final old = store.meta(subject);
    if (old == null && !pythonTruthOf(sent['new'])) {
      // It was merged away or removed here, and never comes back.
      merge.conflicts.add('subject');
      return 0;
    }
    final meta = old ?? (Meta.fromJson(_mapOr(sent['meta']))..rev = 0);
    final plan = _mapOr(sent['plan'])['plan'] == null
        ? null
        : _planOf(subject, sent, merge, meta, isNew: old == null);
    final cards = store.cards(subject);
    final isMoved = merge.cards(_mapOr(sent['cards']), cards, store.warn);
    store.commit(
      subject,
      meta,
      Change(
        plan: plan,
        cards: isMoved || old == null ? cards : null,
        concepts: _concepts(sent['concepts'], store.concepts(subject)),
      ),
    );
    return meta.rev;
  }

  /// The plan to write; what the phone says about the subject goes in [meta].
  Plan? _planOf(
    String subject,
    Json sent,
    _Merge merge,
    Meta meta, {
    required bool isNew,
  }) {
    try {
      final (plan, isWhole) = merge.plan(
        sent['plan']! as Json,
        store.plan(subject),
      );
      if (plan != null) planJson(plan); // one that is too long is refused here
      if (isWhole && !isNew) {
        final theirs = Meta.fromJson(_mapOr(sent['meta']));
        // A change on the PC of either comes with a new plan: none is lost.
        meta
          ..title = theirs.title
          ..goal = theirs.goal;
        _takeStatus(meta, theirs);
      }
      return plan;
    } on RequestError catch (error) {
      store.warn('phone plan of $subject is not usable: ${error.message}');
      merge.conflicts.add('plan');
      return null;
    }
  }

  /// Keeps what the phone [sent], and tells him once.
  void _report(String subject, String id, Object? sent, List<String> items) {
    final file = File('${store.folder(subject).path}/conflicts/$id.json');
    writeJson(file, sent);
    if (reports.read().any((one) => one['phone_change'] == id)) return;
    reports.record({
      'category': 'other',
      'text':
          "The phone's changes to $subject (${items.join(', ')}) clash with "
          "this PC's. The PC's version stayed; the phone's is in ${file.path}.",
      'phone_change': id,
    });
  }
}
