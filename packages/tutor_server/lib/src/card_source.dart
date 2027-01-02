/// Where the engine gets its cards: a subject, or the old deck.
library;

import 'dart:convert';
import 'dart:io';

import 'package:tutor_server/src/backend_mode.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/deck_source.dart';
import 'package:tutor_server/src/learning_fold.dart';
import 'package:tutor_server/src/no_card.dart';
import 'package:tutor_server/src/pick.dart';
import 'package:tutor_server/src/profile.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/retained.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/stored_card.dart';
import 'package:tutor_server/src/subject_rules.dart';
import 'package:tutor_server/src/subject_store.dart';

/// What the engine needs of a subject.
abstract interface class CardSource {
  /// Its id.
  String get subject;

  /// How the tutor speaks about it.
  Profile get profile;

  /// Each card that can be taught or listed.
  List<DeckCard> cards();

  /// The session that taught each card that is done.
  Map<String, String> done();

  /// The cards that the guard lets nobody teach now: they hold no other shut.
  Set<String> waived();

  /// The card that a session opens: [id], or the next one that is not [skip].
  /// [opened] is the module of the live session, which counts as started.
  DeckCard pick(String? id, {String skip = '', String opened = ''});

  /// Records that [card] was taught in [session], or ([isDone] false) was not.
  void mark(String card, String session, {required bool isDone});

  /// What he masters, the oldest first.
  List<String> mastered();

  /// How to question him about [card], if that is known.
  Json? path(String card);

  /// Records concepts and gives the new ones.
  List<String> master(List<String> names, String card, String session);
}

/// The first card that Claude has yet to check and that a session may open now,
/// without [skip]. None on a free model, as only Claude checks.
String? firstUnchecked(View view, Fold fold, {String skip = ''}) {
  if (isFreeBackend) return null;
  for (final module in teachableModules(view, fold)) {
    for (final (id, state) in countedCards(view, module.id, fold)) {
      if (state.unchecked && id != skip) return id;
    }
  }
  return null;
}

/// One subject of the data folder.
class SubjectSource implements CardSource {
  /// [subject] of [curriculum]; the old progress in [store] is kept up too.
  new(this.store, this.curriculum, this.subject)
    : profile = _profileOf(curriculum.subjects, subject);

  static Profile _profileOf(SubjectStore subjects, String subject) {
    final raw = subjects.profile(subject);
    if (raw == null || raw.isEmpty) return Profile.drafted(subject, const {});
    final profile = Profile.of(raw);
    final plan = subjects.plan(subject);
    return plan == null
        ? profile
        : profile.withTopics(raw, {
            for (final module in plan.modules) module.id: module.title,
          });
  }

  /// The old progress.
  final Store store;

  /// All subjects.
  final Curriculum curriculum;

  @override
  final String subject;

  @override
  final Profile profile;

  View _view({bool isGated = false, String only = '', Fold? fold}) {
    final subjects = curriculum.subjects;
    final plan = subjects.plan(subject);
    if (plan == null) {
      throw RequestError(.badRequest, '$subject has no plan yet');
    }
    return View(
      subject,
      plan,
      subjects.cards(subject),
      title: subjects.meta(subject)?.title ?? '',
      refused: isGated
          ? curriculum.phase.refused(subject, [
              for (final module in plan.modules) module.id,
            ])
          : const {},
      only: only,
      retained: fold == null
          ? .none
          : holdOf(subjects, fold, curriculum.clock(), subject: subject),
    );
  }

  /// The subject with the modules that the guard refuses now.
  View view() => _view(isGated: true);

  @override
  List<DeckCard> cards() {
    final view = _view();
    return [
      for (final module in view.plan.modules)
        for (final (id, card) in view.cardsOf(module.id))
          if (!card.isSuspended) asDeckCard(id, card, module, fit: false),
    ];
  }

  @override
  Map<String, String> done() {
    final fold = curriculum.fold();
    return {
      for (final id in fold.taughtIds(subject))
        id: fold.card(subject, id).session,
    };
  }

  @override
  Set<String> waived() => view().waived;

  @override
  DeckCard pick(
    String? id, {
    String skip = '',
    String opened = '',
    String module = '',
  }) {
    final fold = curriculum.fold();
    final now = curriculum.clock();
    final view = _view(isGated: true, only: module, fold: fold);
    if (curriculum.archived().contains(subject)) {
      throw noCardLeft(
        view.title,
        module: null,
        dueAt: null,
        isWriting: false,
        now: now,
        more: {'subject_id': subject, 'due_in_subject': 0},
      );
    }
    // A card that he read without Claude is checked before any new one.
    final wanted = id != null && id.isNotEmpty
        ? id
        : firstUnchecked(view, fold, skip: skip);
    final chosen = wanted == null
        ? pickCard(view, fold, now, skip: skip)
        : explicitCard(view, fold, wanted, now, opened: opened).$1;
    return cards().firstWhere((card) => card.id == chosen);
  }

  /// Throws the refusal of [pick] when [card] is new while a card is due: for a
  /// session that goes on and never picks.
  void holdNew(String card) {
    final fold = curriculum.fold();
    if (fold.taughtIds(subject).contains(card)) return;
    final now = curriculum.clock();
    if (holdOf(curriculum.subjects, fold, now, subject: subject).isHeld) {
      pick(card);
    }
  }

  @override
  void mark(String card, String session, {required bool isDone, int? at}) {
    // The first taught card would open a locked module, so it is refused. One
    // that was taught before may be taught again.
    if (isDone && !curriculum.fold().taughtIds(subject).contains(card)) {
      _refuseLockedModule(card);
    }
    final ref = (subject, card);
    final now = at ?? curriculum.clock();
    curriculum.log.append([
      if (isDone)
        curriculum.events.taught(ref, now, session: session)
      else
        curriculum.events.untaught(ref, now),
    ]);
    isDone ? store.finishCard(card, session) : store.unfinishCard(card);
  }

  void _refuseLockedModule(String id) {
    final view = _view();
    final card = view.cards[id];
    final module = card == null ? null : view.plan.module(card.module);
    if (module == null) return;
    final held = curriculum.phase.refused(subject, [module.id]);
    if (module.status == .locked || held.isNotEmpty) {
      throw RequestError(
        .locked,
        '$id is locked: module ${module.id} is not unlocked yet',
      );
    }
  }

  @override
  Json? path(String card) => curriculum.paths.fresh(subject, card);

  @override
  List<String> mastered() => [
    for (final concept in curriculum.subjects.concepts(subject))
      '${concept['name']}',
  ];

  @override
  List<String> master(List<String> names, String card, String session) {
    final subjects = curriculum.subjects;
    final meta = subjects.needMeta(subject);
    final known = subjects.concepts(subject);
    final have = {for (final concept in known) concept['name']};
    final fresh = {
      for (final name in names)
        if (!have.contains(name)) name,
    };
    if (fresh.isNotEmpty) {
      final at = curriculum.clock();
      subjects.commit(
        subject,
        meta,
        Change(
          concepts: [
            ...known,
            for (final name in fresh)
              {'name': name, 'at': at, 'card': card, 'session': session},
          ],
        ),
      );
    }
    return [...fresh];
  }
}

/// The source of [subject]; the deck in [repo] while the first subject has not
/// moved to the data folder.
CardSource sourceFor(
  Store store,
  Curriculum curriculum,
  Directory repo, [
  String? subject,
]) {
  final name = subject == null || subject.isEmpty ? deckSubject : subject;
  if (curriculum.subjects.meta(name) != null) {
    return SubjectSource(store, curriculum, name);
  }
  if (name == deckSubject) return DeckSource.ofRepo(store, repo);
  throw RequestError(.badRequest, 'unknown subject ${reprOf(name)}');
}

/// The `start` event of a transcript; empty when it has none.
Json transcriptStart(File file) {
  for (final line in const LineSplitter().convert(file.readAsStringSync())) {
    final event = line.trim().isEmpty ? null : jsonDecode(line);
    if (event case {'type': 'start'}) return event as Json;
  }
  return const {};
}

/// The subject of a transcript; null for one from before the subjects.
String? transcriptSubject(File file) => switch (transcriptStart(file)) {
  {'subject': final String subject} => subject,
  _ => null,
};
