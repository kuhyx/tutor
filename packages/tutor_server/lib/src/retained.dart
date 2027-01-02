/// The due gate: every due answer comes before a new card
/// (`DOCS-contract-retained.md`).
///
/// The cards of a finished subject come first in the queue. A card that is
/// taught already and every review are never held.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/learning_fold.dart';
import 'package:tutor_server/src/subject_rules.dart';
import 'package:tutor_server/src/subject_store.dart';
import 'package:tutor_server/src/theory_phase.dart';

/// The cards that are due, as `subject/card` in the order of the queue.
class Retained {
  /// The [cards], the earliest due at [dueAt].
  const new(this.cards, this.dueAt);

  /// No card is due.
  static const none = Retained([], null);

  /// As `subject/card`.
  final List<String> cards;

  /// The earliest time among them, in ms.
  final int? dueAt;

  /// Whether a new card has to wait.
  bool get isHeld => cards.isNotEmpty;

  /// This without the [ids] of [subject], which its own gate names.
  Retained besides(String subject, Iterable<String> ids) {
    final keys = {for (final id in ids) '$subject/$id'};
    final left = [...cards.where((card) => !keys.contains(card))];
    return left.isEmpty ? none : Retained(left, dueAt);
  }
}

/// The time at which [card] is due; null when it is not in the queue.
int? dueOf(CardRecord card, CardFold state) =>
    isOut(card, state) ? null : state.memory?.due.millisecondsSinceEpoch;

typedef _Row = (bool isLater, int due, String key);

int _byRow(_Row one, _Row other) {
  if (one.$1 != other.$1) return one.$1 ? 1 : -1;
  final byDue = one.$2.compareTo(other.$2);
  return byDue != 0 ? byDue : compareByCodePoint(one.$3, other.$3);
}

List<_Row> _rows(
  Map<String, Map<String, CardRecord>> cards,
  Set<String> finished,
  Fold fold,
  int now,
) => [
  for (final MapEntry(key: subject, value: found) in cards.entries)
    for (final MapEntry(key: id, value: card) in found.entries)
      if (dueOf(card, fold.card(subject, id)) case final due? when due <= now)
        (!finished.contains(subject), due, '$subject/$id'),
]..sort(_byRow);

/// The queue over [cards] by subject: those of [finished] subjects first, each
/// part with the oldest first.
List<String> reviewQueue(
  Map<String, Map<String, CardRecord>> cards,
  Set<String> finished,
  Fold fold,
  int now,
) => [for (final (_, _, key) in _rows(cards, finished, fold, now)) key];

/// The finished subjects.
Set<String> finishedSubjects(SubjectStore store) => {
  for (final name in store.subjects())
    if (store.meta(name)?.status == .completed) name,
};

/// What holds a new card of [subject]. For a LeetCode subject only its own due
/// cards do, and those hold no card of another subject.
Retained holdOf(SubjectStore store, Fold fold, int now, {String? subject}) {
  final isGated = gatedSubjects.contains(subject);
  final cards = {
    for (final name in store.subjects())
      if (isGated ? name == subject : !gatedSubjects.contains(name))
        name: store.cards(name),
  };
  final rows = _rows(cards, finishedSubjects(store), fold, now);
  return rows.isEmpty
      ? Retained.none
      : Retained([for (final (_, _, key) in rows) key], rows.first.$2);
}
