/// The Editor's undo of what the tutor did to the cards.
///
/// A restore brings a removed card back with its places in the `requires` of
/// the others, undoes a whole split, or takes a move back. A remove takes a
/// card off that the tutor added, with the others of the same `prereq` edit.
library;

import 'dart:math';

import 'package:tutor_core/tutor_core.dart' hide Json, cardProblems;
import 'package:tutor_server/src/card_editor.dart';
import 'package:tutor_server/src/card_mover.dart';
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/card_splitter.dart';
import 'package:tutor_server/src/card_staging.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/store.dart';

// An older Remove of the Editor left no mark on a card that the tutor added.
const List<String> _removals = [
  'removed',
  'editor_removed',
  'added',
  splitMark,
];
const Set<String> _kept = {'added', 'source', prereqMark, ...moveMarks};

(String, String) _idsOf(Json body) => switch ((body['subject'], body['card'])) {
  (final String subject, final String id) when isSlug(subject) && isSlug(id) =>
    (subject, id),
  _ => throw bad('subject and card must be ids'),
};

/// Takes the live cards off that the split of [id] made.
void _unsplit(Map<String, CardRecord> cards, String id, int now) {
  final children = {
    for (final MapEntry(key: name, value: card) in cards.entries)
      if (card.splitOf == id && !card.isSuspended) name,
  };
  for (final name in children) {
    final child = cards[name]!..isSuspended = true;
    child.tutor = {...child.tutor, 'unsplit': now};
  }
  for (final card in cards.values) {
    card.requires = [...card.requires.where((one) => !children.contains(one))];
  }
}

void _unremove(Map<String, CardRecord> cards, String id, int now) {
  final card = cards[id]!;
  if (card.tutor.containsKey(splitMark)) _unsplit(cards, id, now);
  if (card.tutor['requires_of'] case final Json places) {
    for (final MapEntry(key: name, value: at) in places.entries) {
      final other = cards[name];
      if (other == null || other.requires.contains(id)) continue;
      final place = min(at! as int, other.requires.length);
      other.requires = [...other.requires]..insert(place, id);
    }
  }
  card
    ..isSuspended = false
    ..tutor = {
      for (final MapEntry(:key, :value) in card.tutor.entries)
        if (_kept.contains(key)) key: value,
    };
}

/// Undoes edits.
class CardUndo {
  /// With the files of [editor].
  const new(this.editor);

  /// Reads and writes the cards.
  final CardEditor editor;

  /// Brings the card of [body] back, or takes its move back; gives its id.
  Json restore(Json body) {
    final (subject, id) = _idsOf(body);
    final staged = editor.open(subject);
    final cards = staged.cards;
    final card =
        cards[id] ?? (throw refusal('unknown card ${reprOf(id)} in $subject'));
    final wasRemoved = card.isSuspended;
    if (!(wasRemoved ? _removals : moveMarks).any(card.tutor.containsKey)) {
      throw refusal(
        '$id was not removed by the tutor or the Editor; nothing to restore',
      );
    }
    if (wasRemoved) {
      _unremove(cards, id, editor.all.clock());
    } else {
      revertMoves(cards, id);
    }
    checkStaged(staged, [if (wasRemoved) id]);
    countCards(staged.plan, cards);
    editor.commit(subject, staged);
    return {'card': id};
  }

  /// Removes the card of [body], which the tutor added, with each live card of
  /// the same edit; gives its id.
  Json remove(Json body) {
    final (subject, id) = _idsOf(body);
    final cards = editor.all.subjects.cards(subject);
    final card = cards[id];
    if (card != null && !card.tutor.containsKey('added')) {
      throw refusal('only a card the tutor added can be removed here, not $id');
    }
    editor.removeAll(subject, _editOf(cards, id), byTutor: false);
    return {'card': id};
  }

  static List<String> _editOf(Map<String, CardRecord> cards, String id) {
    final card = cards[id];
    final mark = card?.tutor[prereqMark];
    if (card == null || card.isSuspended || mark == null) return [id];
    return [
      id,
      for (final MapEntry(key: name, value: other) in cards.entries)
        if (name != id &&
            !other.isSuspended &&
            other.tutor[prereqMark] == mark &&
            other.tutor['added'] == card.tutor['added'])
          name,
    ];
  }
}
