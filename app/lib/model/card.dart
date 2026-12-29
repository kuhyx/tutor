/// `subjects/{subj}/cards/{cid}` and `concepts` (curriculum §3).
library;

import 'package:tutor/model/card_visual.dart';
import 'package:tutor/model/json.dart';

/// A study card (worker-written; ids never renamed, cards never deleted).
class StudyCard {
  /// Creates the record.
  const new({
    required this.module,
    required this.order,
    required this.front,
    required this.back,
    required this.source,
    required this.excerpt,
    required this.rev,
    required this.origin,
    this.requires = const [],
    this.created,
    this.suspended = false,
    this.tutor,
    this.mnemonic,
    this.splitOf,
    this.code,
    this.visual,
  });

  /// Parses a card.
  factory fromJson(Object? v) {
    final j = asJson(v, 'card');
    return StudyCard(
      module: str(j, 'module'),
      order: integer(j, 'order'),
      front: str(j, 'front'),
      back: str(j, 'back'),
      source: str(j, 'source'),
      excerpt: str(j, 'excerpt'),
      requires: strings(j, 'requires'),
      rev: integer(j, 'rev'),
      origin: str(j, 'origin'),
      created: intOr(j, 'created'),
      suspended: flag(j, 'suspended'),
      tutor: objOr(j, 'tutor'),
      mnemonic: strOr(j, 'mnemonic'),
      splitOf: strOr(j, 'split_of'),
      code: strOr(j, 'code'),
      visual: CardVisual.parse(j['visual']),
    );
  }

  /// Module id.
  final String module;

  /// Order within the module.
  final int order;

  /// Question (<= 25 words).
  final String front;

  /// Answer (<= 30 words).
  final String back;

  /// https source URL.
  final String source;

  /// Verbatim excerpt from [source].
  final String excerpt;

  /// Same-subject card ids taught first.
  final List<String> requires;

  /// Revision; a flag only counts for the rev it was raised on.
  final int rev;

  /// `seed`, `generated` or `edited`.
  final String origin;

  /// Creation time (ms).
  final int? created;

  /// Hidden from teaching and review.
  final bool suspended;

  /// The tutor's mark: `{"added": ms}`, `{"removed" | "editor_removed": ms,
  /// "requires_of": {...}}` (curriculum §3), `prereq_for`, `requires_was`,
  /// `moved` (deck-edits §1); null = untouched.
  final Json? tutor;

  /// A memory aid shown under [back] (struggle §1; not excerpt-checked).
  final String? mnemonic;

  /// The card this one was split from (struggle §2; never edited).
  final String? splitOf;

  /// A code skeleton shown as monospace under [back], layout kept
  /// (curriculum §3; not excerpt-checked).
  final String? code;

  /// A drawing on one side of the card (not excerpt-checked).
  final CardVisual? visual;

  /// Suspended by the tutor: the Editor offers Restore.
  bool get removedByTutor => suspended && tutor?['removed'] != null;

  /// Suspended by the Editor's Remove, with the `requires` positions kept.
  bool get removedByEditor => suspended && tutor?['editor_removed'] != null;

  /// The original of a split (struggle §2): Restore reverts the whole split.
  bool get removedBySplit => suspended && tutor?['split'] != null;

  /// A tutor-added card the Editor suspended before it kept a record: Restore
  /// only un-suspends it.
  bool get removedUnrecorded =>
      suspended &&
      tutor?['added'] != null &&
      tutor?['removed'] == null &&
      tutor?['editor_removed'] == null &&
      tutor?['split'] == null;

  /// The card a tutor's `prereq` edit made this one for (deck-edits §1):
  /// the Editor's Remove takes every card of that edit.
  String? get prereqFor => switch (tutor?['prereq_for']) {
    final String id when id.isNotEmpty => id,
    _ => null,
  };

  /// Live, and the tutor moved it or set its prerequisites (deck-edits §3):
  /// Restore reverts that.
  bool get restructured =>
      !suspended && (tutor?['moved'] != null || tutor?['requires_was'] != null);

  /// The Editor offers Restore.
  bool get restorable =>
      removedByTutor ||
      removedByEditor ||
      removedBySplit ||
      removedUnrecorded ||
      restructured;

  /// Added by the tutor and live: the Editor offers Remove.
  bool get addedByTutor => !suspended && tutor?['added'] != null;

  /// Wire form.
  Json toJson() => compact({
    'module': module,
    'order': order,
    'front': front,
    'back': back,
    'source': source,
    'excerpt': excerpt,
    'requires': requires.isEmpty ? null : requires,
    'rev': rev,
    'origin': origin,
    'created': created,
    'suspended': suspended,
    'tutor': tutor,
    'mnemonic': mnemonic,
    'split_of': splitOf,
    'code': code,
    'visual': visual?.toJson(),
  });
}

/// One `concepts` entry (array, appended by the worker).
class Concept {
  /// Creates the record.
  const new({required this.name, required this.at, this.card, this.session});

  /// Parses an entry.
  factory fromJson(Object? v) {
    final j = asJson(v, 'concept');
    return Concept(
      name: str(j, 'name'),
      at: integer(j, 'at'),
      card: strOr(j, 'card'),
      session: strOr(j, 'session'),
    );
  }

  /// Concept name (free text: never a key).
  final String name;

  /// When mastered.
  final int at;

  /// Card it was mastered on.
  final String? card;

  /// Session it was mastered in.
  final String? session;

  /// Wire form.
  Json toJson() =>
      compact({'name': name, 'at': at, 'card': card, 'session': session});
}
