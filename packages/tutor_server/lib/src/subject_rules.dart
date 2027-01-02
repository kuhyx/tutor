/// When a module opens, and when it is mastered:
/// `DOCS-contract-curriculum.md`, part 6. Only the log counts, never the
/// memory model.
///
/// A card is reviewed once an answer in the app, no drill, was good since it
/// was taught. A module whose cards are all reviewed is mastered and stays so.
/// A module opens when each one that it requires is mastered.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/learning_fold.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/retained.dart';
import 'package:tutor_server/src/subject_store.dart';

const int _goodGapMs = 20 * 3600 * 1000;

/// A card with its id.
typedef CardRow = (String id, CardRecord card);

/// A subject as it was read for one decision.
class View {
  /// The [plan] and the [cards] of [subject].
  new(
    this.subject,
    this.plan,
    this.cards, {
    this.title = '',
    this.refused = const {},
    this.only = '',
    this.retained = .none,
  });

  /// Its id.
  final String subject;

  /// Its plan.
  final Plan plan;

  /// Its cards by id.
  final Map<String, CardRecord> cards;

  /// What he sees in place of the id.
  final String title;

  /// The modules that the guard lets nobody teach now.
  final Set<String> refused;

  /// The next card comes from this module; empty for any.
  final String only;

  /// The due cards, which come before a new one.
  final Retained retained;

  /// The cards of the refused modules: they hold no other card shut.
  late final Set<String> waived = {
    for (final MapEntry(key: id, value: card) in cards.entries)
      if (refused.contains(card.module)) id,
  };

  late final List<CardRow> _inOrder = inPlanOrder(cards, plan);

  /// The cards of the module [id], in order.
  List<CardRow> cardsOf(String id) => [
    for (final row in _inOrder)
      if (row.$2.module == id) row,
  ];
}

/// Whether he knew it at his last answer, 20 hours or more after the teaching.
bool isGood(CardFold state) => switch ((state.taughtAt, state.reviews)) {
  (final int taught, [..., (final at, final rating)]) =>
    rating >= Grade.good.value && at >= taught + _goodGapMs,
  _ => false,
};

/// Whether he knew it once in the app since it was taught.
bool isReviewed(CardFold state) => state.taught && state.appGood;

/// Whether [card] is out of the queue: suspended, or flagged as it is now.
bool isOut(CardRecord card, CardFold state) =>
    card.isSuspended || state.flagRevs.contains(card.rev);

/// The cards of [module] that count, each with its state.
List<(String, CardFold)> countedCards(View view, String module, Fold fold) => [
  for (final (id, card) in view.cardsOf(module))
    if (fold.card(view.subject, id) case final state when !isOut(card, state))
      (id, state),
];

/// The share of its cards that he knows; 0 without any.
double recallOf(View view, String module, Fold fold) {
  final states = countedCards(view, module, fold);
  if (states.isEmpty) return 0;
  return states.where((row) => isGood(row.$2)).length / states.length;
}

/// Whether [module] may open. Once a card of it is taught it stays open.
bool isUnlocked(View view, Module module, Fold fold) {
  if (!view.plan.isApproved) return false;
  final taught = fold.taughtIds(view.subject);
  if (view.cardsOf(module.id).any((row) => taught.contains(row.$1))) {
    return true;
  }
  return module.waiting.isEmpty &&
      module.requires.every((id) => view.plan.module(id)?.status == .mastered);
}

/// Brings the status and the recall of each module up to date, in the order of
/// the plan, so that a mastered one opens the next in the same pass. Gives the
/// modules that opened.
List<String> advanceStatuses(View view, Fold fold) {
  final opened = <String>[];
  for (final module in view.plan.modules) {
    // Only a failed one has an error: this is an old one.
    if (module.status.isOpen) module.error = null;
    final share = recallOf(view, module.id, fold);
    module.recall = double.parse(pythonFixed(share, 4));
    final states = countedCards(view, module.id, fold);
    final isShut = module.status == .locked || module.status == .failed;
    if (module.status == .ready &&
        states.isNotEmpty &&
        states.every((row) => isReviewed(row.$2))) {
      module.status = .mastered;
    } else if (module.isPregenerated &&
        isShut &&
        isUnlocked(view, module, fold)) {
      // Its cards are there already. Where that failed, they are written now.
      final hasCards = view
          .cardsOf(module.id)
          .any((row) => !row.$2.isSuspended);
      module
        ..status = module.status == .locked && hasCards ? .ready : .generating
        ..isPregenerated = false
        ..error = null;
      opened.add(module.id);
    } else if (module.status == .locked && isUnlocked(view, module, fold)) {
      module.status = .generating;
      opened.add(module.id);
    }
  }
  return opened;
}
