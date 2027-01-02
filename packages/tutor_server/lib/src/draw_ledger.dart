/// The cards that were asked a drawing for: a timer asks once.
///
/// So a card whose drawing was refused is not paid for again at every run, and
/// a drawing that kuhy took off a card stays off.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/subject_store.dart';

/// Keeps them in a file beside the subjects.
class DrawLedger {
  /// Of the cards of [subjects].
  const new(this.subjects);

  /// The name of the file.
  static const name = 'draw-cards-asked.json';

  /// The subjects.
  final SubjectStore subjects;

  File get _file => File('${subjects.root.path}/$name');

  /// `subject/card` of each card asked before.
  Set<String> asked() => switch (readJson(_file)) {
    final List<Object?> known => {...known.whereType<String>()},
    _ => {},
  };

  /// Adds the cards [ids] of [subject].
  void note(String subject, Iterable<String> ids) {
    final before = asked();
    final after = {...before, for (final id in ids) '$subject/$id'};
    if (after.length == before.length) return;
    writeJson(_file, [...after]..sort(compareByCodePoint));
  }

  /// Adds each card that holds a drawing now, whoever drew it.
  void noteDrawn() {
    for (final subject in subjects.subjects(withArchived: true)) {
      note(subject, [
        for (final MapEntry(key: id, value: card)
            in subjects.cards(subject).entries)
          if (card.visual.isNotEmpty) id,
      ]);
    }
  }
}
