/// What the events of the learning log say of each card.
///
/// Only the events count, so the app and the server agree: see
/// `DOCS-contract-curriculum.md`, parts 4 and 5, and the cases in
/// `contract/fsrs_vectors.json`.
library;

import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/learning_log.dart';
import 'package:tutor_server/src/store.dart';

/// Two answers of one card on two devices this close are one answer.
const dedupeMs = 60000;

const _workerKinds = {'taught', 'untaught'};
const _noCard = {
  'review_undo', 'subject_archive', 'subject_unarchive', //
  'cap_lift', 'new_cap',
};
final _scheduler = Fsrs6();

/// An answer: its time in ms, and the rating.
typedef Answer = (int at, int rating);

/// One card.
class CardFold {
  /// The last time it was taught; null while it is not.
  int? taughtAt;

  /// The session that taught it.
  String session = '';

  /// Its place in the queue; null while it is not taught.
  FsrsCard? memory;

  /// The answers since it was taught.
  List<Answer> reviews = [];

  /// The `rev` of the card at each of [reviews].
  List<int> revs = [];

  /// The `rev` of each flag.
  final Set<int> flagRevs = {};

  /// Each time it was taught while it was not.
  final List<int> newAt = [];

  /// An answer that was good, and no drill, since it was taught.
  bool appGood = false;

  /// Taught without Claude, who still has to check it.
  bool unchecked = false;

  /// Taught by the phone alone: no guard counts it.
  bool phone = false;

  /// In the queue.
  bool get taught => taughtAt != null;

  /// The answers in a row, newest first, that said "again" at [rev]. An answer
  /// to other words of the card does not count and does not end the row.
  int struggle(int rev) {
    var run = 0;
    for (var at = reviews.length - 1; at >= 0; at--) {
      if (revs[at] != rev) continue;
      if (reviews[at].$2 != Grade.again.value) break;
      run++;
    }
    return run;
  }

  /// Its place in the queue, as the contract writes it.
  Json? get fsrsState => switch (memory) {
    null => null,
    final card => {
      'due': card.due.millisecondsSinceEpoch,
      'stability': card.stability,
      'difficulty': card.difficulty,
      'state': card.state,
    },
  };

  void _review(Json event, {required bool isDrill}) {
    final at = event['at']! as int;
    final rating = event['r']! as int;
    _answer(at, rating);
    reviews.add((at, rating));
    revs.add(event['rev'] as int? ?? 1);
    if (!isDrill && rating >= Grade.good.value) appGood = true;
  }

  void _answer(int at, int rating) {
    final when = DateTime.fromMillisecondsSinceEpoch(at, isUtc: true);
    final grade = Grade.parse(rating);
    memory = switch (memory) {
      null => _scheduler.first(grade, when),
      final card => _scheduler.review(card, grade, when),
    };
  }

  void _teach(Json event) {
    final at = event['at']! as int;
    // The phone takes nothing back of what the PC taught.
    final byPhone = event['phone'] == true && (!taught || phone);
    if (!taught) newAt.add(at);
    _clear();
    taughtAt = at;
    session = event['session'] as String? ?? '';
    _answer(at, Grade.good.value);
    phone = unchecked = byPhone;
  }

  void _clear() {
    taughtAt = memory = null;
    reviews = [];
    revs = [];
    appGood = unchecked = phone = false;
  }

  void _mark(Json event) {
    if (event['phone'] == true) return; // the phone checks nothing
    unchecked = event['k'] == 'unchecked' && taught;
    phone = phone && unchecked;
  }
}

/// The whole log.
class Fold {
  /// Each card that has an event.
  Map<CardRef, CardFold> cards = {};

  /// The events that count, in order.
  List<Json> kept = [];

  /// The ids of answers that another device had already.
  final List<String> dropped = [];

  /// The ids of answers to cards that were not taught.
  final List<String> ignored = [];

  /// The ids of answers that were taken back.
  final List<String> undone = [];

  /// The card, or an empty one.
  CardFold card(String subject, String card) =>
      cards[(subject, card)] ?? CardFold();

  /// The ids of the cards of [subject] that are taught.
  Set<String> taughtIds(String subject) => {
    for (final MapEntry(key: (of, card), value: fold) in cards.entries)
      if (of == subject && fold.taught) card,
  };

  /// Those that a guard may count: not taught by the phone alone.
  Set<String> pcTaughtIds(String subject) => {
    for (final id in taughtIds(subject))
      if (!cards[(subject, id)]!.phone) id,
  };

  /// Takes out the cards and the events of [subjects].
  void leaveOut(Set<String> subjects) {
    cards.removeWhere((ref, _) => subjects.contains(ref.$1));
    kept.removeWhere((event) => subjects.contains(event['s']));
  }
}

/// The devices that teach. Their answers are drills.
Set<String> workers(Iterable<Json> events) => {
  for (final event in events)
    if (_workerKinds.contains(event['k'])) event['dev']! as String,
};

/// An answer that is a drill: it says so, or it comes from one of [workerDevs].
bool isDrill(Json event, Set<String> workerDevs) =>
    event['src'] == 'drill' || workerDevs.contains(event['dev']);

/// The ids that some `review_undo` names.
Set<String> undoneIds(Iterable<Json> events) => {
  for (final event in events)
    if (event['k'] == 'review_undo') event['of']! as String,
};

/// Folds [events], as [LearningLog.read] gives them.
Fold foldEvents(List<Json> events) {
  final out = Fold();
  final recent = <CardRef, List<Json>>{};
  // From the whole log first, so the order changes nothing.
  final workerDevs = workers(events);
  final undone = undoneIds(events);
  for (final event in [...events]..sort(byTime)) {
    final kind = event['k']! as String;
    if (_noCard.contains(kind)) {
      out.kept.add(event);
      continue;
    }
    final id = event['eid']! as String;
    if (kind == 'review' && undone.contains(id)) {
      out.undone.add(id);
      continue;
    }
    final ref = (event['s']! as String, event['c']! as String);
    final card = out.cards.putIfAbsent(ref, CardFold.new);
    switch (kind) {
      case 'review':
        if (!card.taught) {
          out.ignored.add(id);
          continue;
        }
        final at = event['at']! as int;
        final near = [
          for (final one in recent[ref] ?? const <Json>[])
            if (at - (one['at']! as int) < dedupeMs) one,
        ];
        if (near.any((one) => one['dev'] != event['dev'])) {
          out.dropped.add(id);
          continue;
        }
        recent[ref] = [...near, event];
        card._review(event, isDrill: isDrill(event, workerDevs));
      case 'taught':
        card._teach(event);
      case 'untaught':
        card._clear();
      case 'unchecked' || 'checked':
        card._mark(event);
      default:
        card.flagRevs.add(event['rev']! as int);
    }
    out.kept.add(event);
  }
  return out;
}
