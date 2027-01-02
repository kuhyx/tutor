/// The drill: a question with options on a card that was taught, for when
/// Claude is out.
///
/// The card that is due first is asked, those of a finished subject before any
/// other. An answer is graded by code and logged as a review, as the app does,
/// but marked as a pick: it never counts as recalled. The time pays as in a
/// lesson. The open question is only in memory: after a restart its answer is
/// refused with `unknown_prompt`.
library;

import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/card_source.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/deck_source.dart';
import 'package:tutor_server/src/distractors.dart';
import 'package:tutor_server/src/learning_fold.dart';
import 'package:tutor_server/src/learning_log.dart';
import 'package:tutor_server/src/ledger_tags.dart' as tags;
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/quiz_run.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/retained.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/unit_credit.dart';

/// The rating of a right pick.
const int goodPick = 3;

/// The rating of a wrong one.
const int againPick = 1;

/// So many due cards are tried for a question that fits one page.
const fitTries = 20;

/// The open question.
typedef DrillPrompt = ({
  String id,
  String subject,
  DeckCard card,
  List<String> options,
  int answer,
  double shownAt,
  int rev,
});

/// A taught card, when it is due, and the [pool] of its wrong options.
typedef _Taught = ({
  String subject,
  DeckCard card,
  int due,
  int rev,
  List<DeckCard> pool,
});

/// What the page shows of the outage that lasts [now].
Json? outageShown(OutageLog outages, double now) =>
    switch (outages.current(now)) {
      null => null,
      final found => {'until': found.end, 'reason': found.reason},
    };

/// The drill of one data folder, with one open question at most.
class Drill {
  /// Over the subjects of [curriculum] and the old deck in [repo].
  new(
    this.store,
    this.curriculum,
    this.repo,
    UnitCredit credit, {
    Random? random,
  }) : runs = QuizRuns(store.root, 'drill', credit, random: random),
       _outages = OutageLog(store.root, warn: curriculum.warn),
       _ids = UlidGenerator(random: random);

  /// The old progress.
  final Store store;

  /// All subjects.
  final Curriculum curriculum;

  /// Where the old deck is.
  final Directory repo;

  /// Its sessions.
  final QuizRuns runs;

  final OutageLog _outages;
  final UlidGenerator _ids;

  /// The question that waits for an answer.
  DrillPrompt? pending;

  /// When a card was answered here, in ms: one that is in no queue has to
  /// rotate too.
  final Map<CardRef, int> _answered = {};

  /// The next question of [subject], or of all, in the place of an open one;
  /// `{"empty": true}` when nothing was taught.
  Json next(String? subject, double at) {
    final found = _taught(subject);
    if (found.isEmpty) return {'empty': true};
    final now = (at * 1000).truncate();
    final finished = finishedSubjects(curriculum.subjects);
    int late(_Taught one) =>
        finished.contains(one.subject) && one.due <= now ? 0 : 1;
    found.sort((one, other) {
      for (final order in [
        late(one).compareTo(late(other)),
        one.due.compareTo(other.due),
        compareByCodePoint(one.subject, other.subject),
      ]) {
        if (order != 0) return order;
      }
      return compareByCodePoint(one.card.id, other.card.id);
    });
    final id = _ids.next(at: now);
    final (item, (shown, answer)) = _firstFitting(found, id);
    final card = item.card;
    pending = (
      id: id,
      subject: item.subject,
      card: card,
      options: shown,
      answer: answer,
      shownAt: at,
      rev: item.rev,
    );
    runs.log(runs.runAt(at), {'type': 'prompt', 'id': id, 'card': card.id});
    return {
      'prompt_id': id,
      'card': {'subject': item.subject, 'id': card.id, 'front': card.front},
      'options': shown,
      'today': runs.today(at),
      'unavailable': outageShown(_outages, at),
    };
  }

  /// Grades the [choice] for the question [id], logs the review and pays.
  Future<Json> answer(String id, int choice, double at) async {
    final (prompt, run) = (pending, runs.current);
    if (prompt == null || run == null || prompt.id != id) {
      throw const RequestError(
        .unknownPrompt,
        'that drill question is no longer open; ask for the next one',
      );
    }
    final many = prompt.options.length;
    if (choice < 0 || choice >= many) {
      throw RequestError(
        .badRequest,
        'choice $choice is not one of the $many options',
      );
    }
    pending = null;
    final (card, isRight) = (prompt.card, choice == prompt.answer);
    final ref = (prompt.subject, card.id);
    final answered = (at * 1000).truncate();
    curriculum.log.append([
      {
        ...curriculum.events.review(
          ref,
          rating: isRight ? goodPick : againPick,
          shown: (prompt.shownAt * 1000).truncate(),
          at: answered,
          rev: prompt.rev,
        ),
        'src': 'drill',
      },
    ]);
    _answered[ref] = answered;
    final rows = await runs.accrue(
      run,
      shown: prompt.shownAt,
      at: at,
      taught: (
        subject: prompt.subject,
        module: card.topic.stem,
        activity: tags.review,
      ),
    );
    runs.log(run, {'type': 'answer', 'card': card.id, 'correct': isRight});
    return {
      'correct': isRight,
      'answer_index': prompt.answer,
      'back': card.back,
      'excerpt': card.excerpt,
      'source': card.source,
      'minute_credited': isPaid(rows),
      'today': runs.today(at),
    };
  }

  /// The taught cards of [subject], or of all with the old deck.
  List<_Taught> _taught(String? subject) {
    final fold = curriculum.fold();
    final names = subject != null && subject.isNotEmpty
        ? [subject]
        : {...curriculum.subjects.subjects(), deckSubject};
    return [for (final name in names) ..._of(name, fold)];
  }

  Iterable<_Taught> _of(String name, Fold fold) sync* {
    final source = sourceFor(store, curriculum, repo, name);
    final List<DeckCard> pool;
    try {
      pool = source.cards();
    } on RequestError catch (error) {
      // Its plan is not written yet.
      curriculum.warn('the drill skips $name: ${error.message}');
      return;
    }
    final done = store.progress()['cards_done']! as Json;
    final taught = {
      ...source.done().keys,
      if (name == deckSubject) ...done.keys,
    };
    final records = curriculum.subjects.cards(name);
    for (final card in pool) {
      if (!taught.contains(card.id)) continue;
      final due =
          fold.card(name, card.id).memory?.due.millisecondsSinceEpoch ??
          _finishedAt(done[card.id]);
      yield (
        subject: name,
        card: card,
        due: max(due, _answered[(name, card.id)] ?? 0),
        rev: records[card.id]?.rev ?? 1,
        pool: pool,
      );
    }
  }

  /// The time in ms of an entry of `cards_done`; 0 when it has none.
  int _finishedAt(Object? entry) {
    final said = entry is Json ? entry['at'] : null;
    final at = said is String ? DateTime.tryParse(said) : null;
    if (at != null) return at.millisecondsSinceEpoch;
    curriculum.warn(
      'progress.json: no time in ${reprOf(said)}; asked as the oldest',
    );
    return 0;
  }
}

/// The first of [found] that fits a phone with one wrong option at least.
///
/// When none of the first [fitTries] does, the first one is asked all the same
/// and the app makes it smaller.
(_Taught, Options) _firstFitting(List<_Taught> found, String seed) {
  for (final one in found.take(fitTries)) {
    final options = optionsFor(one.card, one.pool, seed);
    if (isGoodQuestion(one.card, options.$1)) return (one, options);
  }
  return (found.first, optionsFor(found.first.card, found.first.pool, seed));
}
