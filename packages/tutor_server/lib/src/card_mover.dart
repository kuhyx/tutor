/// The edits `requires` and `move`, and their undo.
///
/// No card may need one of a later module: that module only opens when the
/// earlier one is taught, so the two could never be taught. Neither edit
/// changes a `rev`. Each leaves a mark on the card, so that the Editor can take
/// it back in one step.
library;

import 'dart:math';

import 'package:tutor_server/src/card_editor.dart';
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/card_staging.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/store.dart';

const _was = 'requires_was';
const _moved = 'moved';

/// The marks on a live card that a restore takes back.
const List<String> moveMarks = [_was, _moved];

CardRecord _live(Map<String, CardRecord> cards, String subject, String id) {
  final card =
      cards[id] ?? (throw refusal('unknown card ${reprOf(id)} in $subject'));
  return card.isSuspended ? throw refusal('$id is removed') : card;
}

/// Why a card that requires or is one of [touched] needs a later module; null
/// when none does.
String? forwardProblem(
  Map<String, CardRecord> cards,
  Plan plan,
  Set<String> touched,
) {
  final rank = {for (final (at, one) in plan.modules.indexed) one.id: at};
  for (final MapEntry(key: id, value: card) in cards.entries) {
    for (final need in card.requires) {
      if (!touched.contains(id) && !touched.contains(need)) continue;
      final other = cards[need]!.module;
      if (rank[other]! > rank[card.module]!) {
        return '$id cannot require $need: $need is in the later topic $other, '
            'which opens only after ${card.module} is taught';
      }
    }
  }
  return null;
}

/// Moves cards and changes what they require.
class CardMover {
  /// With the files of [editor].
  const new(this.editor);

  /// Reads and writes the cards.
  final CardEditor editor;

  void _commit(String subject, Staged staged, String id) {
    checkStaged(staged, const []); // no card changes what it says
    if (forwardProblem(staged.cards, staged.plan, {id}) case final why?) {
      throw refusal(why);
    }
    countCards(staged.plan, staged.cards);
    editor.commit(subject, staged);
  }

  /// Lets the card [id] require exactly [ids]; gives it and the new ones.
  (CardRecord, List<String>) setRequires(
    String subject,
    String id,
    List<String> ids,
  ) {
    final staged = editor.open(subject);
    final card = _live(staged.cards, subject, id);
    final want = [
      ...{...ids},
    ];
    for (final need in want) {
      _live(staged.cards, subject, need);
    }
    final before = card.requires;
    if (_isSame(want, before)) {
      throw refusal('$id already requires exactly that');
    }
    card
      ..tutor = {
        ...card.tutor,
        _was: {'at': editor.all.clock(), 'requires': before},
      }
      ..requires = want;
    _commit(subject, staged, id);
    return (card, [...want.where((one) => !before.contains(one))]);
  }

  static bool _isSame(List<String> one, List<String> other) =>
      one.length == other.length &&
      one.indexed.every((item) => other[item.$1] == item.$2);

  /// The place that the card [id] gets in [module]; null for the last one.
  static int? _slot(
    Map<String, CardRecord> cards,
    String subject,
    String module,
    String id, {
    required String before,
    required String after,
  }) {
    if (before.isNotEmpty && after.isNotEmpty) {
      throw refusal('give before or after, not both');
    }
    final next = before.isEmpty ? after : before;
    if (next.isEmpty) return null;
    final other = _live(cards, subject, next);
    if (next == id) throw refusal('$id cannot move next to itself');
    if (other.module != module) {
      throw refusal('$next is in ${other.module}, not $module');
    }
    return before.isEmpty ? other.order + 1 : other.order;
  }

  /// Puts the card [id] in [topic] (its own when empty): right [before] or
  /// [after] a card of it, or last.
  CardRecord move(
    String subject,
    String id,
    String topic, {
    String before = '',
    String after = '',
  }) {
    final staged = editor.open(subject);
    final cards = staged.cards;
    final card = _live(cards, subject, id);
    final module = topic.isEmpty
        ? card.module
        : moduleNamed(staged.plan, topic).id;
    final slot = _slot(
      cards,
      subject,
      module,
      id,
      before: before,
      after: after,
    );
    final others = [
      for (final MapEntry(key: name, value: other) in cards.entries)
        if (name != id && other.module == module) other,
    ];
    if (slot != null) {
      for (final other in others) {
        if (other.order >= slot) other.order++;
      }
    }
    card
      ..tutor = {
        ...card.tutor,
        _moved: {
          'at': editor.all.clock(),
          'module': card.module,
          'order': card.order,
          'shifted': slot,
        },
      }
      ..module = module
      ..order = slot ?? others.map((one) => one.order).fold(0, max) + 1;
    _commit(subject, staged, id);
    return card;
  }
}

/// Takes the marked edits of the live card [id] back.
void revertMoves(Map<String, CardRecord> cards, String id) {
  final card = cards[id]!;
  if (card.tutor[_was] case {'requires': final List<Object?> before}) {
    card.requires = [
      for (final one in before.cast<String>())
        if (cards[one] case CardRecord(isSuspended: false)) one,
    ];
  }
  if (card.tutor[_moved] case final Json moved when moved.isNotEmpty) {
    // The cards that the move pushed down come up again.
    if (moved['shifted'] case final int slot) {
      for (final MapEntry(key: name, value: other) in cards.entries) {
        if (name != id && other.module == card.module && other.order > slot) {
          other.order--;
        }
      }
    }
    card
      ..module = moved['module']! as String
      ..order = moved['order']! as int;
  }
  card.tutor = {
    for (final MapEntry(:key, :value) in card.tutor.entries)
      if (!moveMarks.contains(key)) key: value,
  };
}
