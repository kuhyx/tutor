/// The reading: new cards without a model, for when Claude is out.
///
/// It shows the next card that was never taught and that a session may open.
/// The reviews that hold back a new module do not hold the reading, but no new
/// module opens while an earlier one has cards that Claude did not check yet:
/// those must not pile up. Nothing is read while a card is due.
///
/// A card that was read is taught, and Claude checks it first when he is back.
/// "Again" also logs a review, so the card is due in one day, not in two.
library;

import 'dart:math';

import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/card_source.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/drill.dart';
import 'package:tutor_server/src/learning_fold.dart';
import 'package:tutor_server/src/no_card.dart';
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/pick.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/quiz_run.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/retained.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/stored_card.dart';
import 'package:tutor_server/src/subject_rules.dart';
import 'package:tutor_server/src/unit_credit.dart';

/// He knew it.
const gotItRating = 'got_it';

/// He did not.
const againRating = 'again';

/// The open card.
typedef ReadPrompt = ({
  String id,
  String subject,
  String module,
  DeckCard card,
  int rev,
  double shownAt,
});

/// The reading in one data folder, with one open card at most.
class ReadMode {
  /// Over the subjects of [curriculum].
  new(this.store, this.curriculum, UnitCredit credit, {Random? random})
    : runs = QuizRuns(store.root, 'read', credit, random: random),
      _outages = OutageLog(store.root, warn: curriculum.warn),
      _ids = UlidGenerator(random: random);

  /// The old progress.
  final Store store;

  /// All subjects.
  final Curriculum curriculum;

  /// Its sessions.
  final QuizRuns runs;

  final OutageLog _outages;
  final UlidGenerator _ids;

  /// The card that waits for its rating.
  ReadPrompt? pending;

  /// The next card of [subject], or of all, in the place of an open one;
  /// `{"empty": true}` when there is none, or a card is due.
  Json next(String? subject, double at) {
    final now = (at * 1000).truncate();
    final held = holdOf(
      curriculum.subjects,
      curriculum.fold(),
      now,
      subject: subject,
    );
    if (held.isHeld) return {'empty': true, 'retained_due': held.cards.length};
    final found = _first(subject, at, now);
    if (found == null) return {'empty': true};
    pending = found;
    final card = found.card;
    runs.log(runs.runAt(at), {
      'type': 'prompt',
      'id': found.id,
      'card': card.id,
    });
    return {
      'prompt_id': found.id,
      'card': {
        'subject': found.subject,
        'id': card.id,
        'module': found.module,
        'front': card.front,
        'back': card.back,
        'excerpt': card.excerpt,
        'source': card.source,
      },
      'today': runs.today(at),
      'unavailable': outageShown(_outages, at),
    };
  }

  /// Marks the card of [id] as taught but not checked, and pays. The [rating]
  /// is `got_it` or `again`.
  Future<Json> rate(String id, String rating, double at) async {
    final (prompt, run) = (pending, runs.current);
    if (prompt == null || run == null || prompt.id != id) {
      throw const RequestError(
        .unknownPrompt,
        'that card is no longer open to read; ask for the next one',
      );
    }
    if (rating != gotItRating && rating != againRating) {
      throw RequestError(.badRequest, '${reprOf(rating)} is not a read rating');
    }
    pending = null;
    _write(prompt, run, at, isAgain: rating == againRating);
    final rows = await runs.accrue(
      run,
      shown: prompt.shownAt,
      at: at,
      taught: (subject: prompt.subject, module: prompt.module, activity: null),
    );
    runs.log(run, {'type': 'rate', 'card': prompt.card.id, 'rating': rating});
    return {
      'rated': rating,
      'minute_credited': isPaid(rows),
      'today': runs.today(at),
    };
  }

  /// The events are 1 ms apart: the log is read in the order of the time.
  void _write(
    ReadPrompt prompt,
    QuizRun run,
    double at, {
    required bool isAgain,
  }) {
    final ref = (prompt.subject, prompt.card.id);
    final taughtAt = curriculum.clock();
    SubjectSource(
      store,
      curriculum,
      prompt.subject,
    ).mark(prompt.card.id, run.id, isDone: true, at: taughtAt);
    final end = taughtAt + 2;
    final gap = max(0, ((at - prompt.shownAt) * 1000).truncate());
    curriculum.log.append([
      curriculum.events.unchecked(ref, taughtAt + 1, 'read'),
      if (isAgain)
        curriculum.events.review(
          ref,
          rating: againPick,
          shown: end - gap,
          at: end,
          rev: prompt.rev,
        ),
    ]);
  }

  ReadPrompt? _first(String? subject, double at, int now) {
    final names = subject != null && subject.isNotEmpty
        ? [subject]
        : curriculum.subjects.subjects();
    final (hidden, fold) = (curriculum.archived(), curriculum.fold());
    for (final name in names) {
      if (hidden.contains(name) || curriculum.subjects.meta(name) == null) {
        continue;
      }
      final View view;
      try {
        view = SubjectSource(store, curriculum, name).view();
      } on RequestError catch (error) {
        // Its plan is not written yet.
        curriculum.warn('the reading skips $name: ${error.message}');
        continue;
      }
      if (_readable(view, fold, now) case (final id, final module)?) {
        final record = view.cards[id]!;
        return (
          id: _ids.next(at: now),
          subject: name,
          module: module.id,
          card: asDeckCard(id, record, module, fit: false),
          rev: record.rev,
          shownAt: at,
        );
      }
    }
    return null;
  }
}

/// The first card to read; null when it would open a module while an earlier
/// one has cards to check.
Place? _readable(View view, Fold fold, int now) {
  final found = untaughtCards(view, fold).firstOrNull;
  if (found == null || isStarted(view, fold, found.$2.id)) return found;
  final ahead = gateOf(view, fold, now, before: found.$2.id);
  return uncheckedOf(view, fold, ahead.cards).isEmpty ? found : null;
}
