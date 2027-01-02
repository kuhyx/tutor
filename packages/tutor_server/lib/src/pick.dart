/// The gate before a module and the next card
/// (`DOCS-contract-curriculum.md`, part 6).
///
/// The first card of a module opens once each earlier module is taught, all of
/// it is reviewed, and no card is due. A module that was started is never held
/// by that; the due gate ([View.retained]) holds every new card.
library;

import 'dart:math';

import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/learning_fold.dart';
import 'package:tutor_server/src/no_card.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/retained.dart';
import 'package:tutor_server/src/subject_rules.dart';

/// A card with its module.
typedef Place = (String id, Module module);

/// Whether each card that [card] requires is taught, or refused by the guard.
bool _isOpen(View view, CardRecord card, Fold fold) {
  final taught = fold.taughtIds(view.subject);
  return !card.isSuspended &&
      card.requires.every(
        (id) => taught.contains(id) || view.waived.contains(id),
      );
}

/// What stands before a new module.
class Gate {
  /// Creates it.
  const new({
    this.blocker,
    this.cards = const [],
    this.isWriting = false,
    this.hasUntaught = false,
  });

  /// The first earlier module with a card to review.
  final Module? blocker;

  /// The cards to review, in the order of the plan; then those that are due.
  final List<String> cards;

  /// The cards of an earlier module are being written.
  final bool isWriting;

  /// An earlier module has a card that is not taught.
  final bool hasUntaught;

  /// Nothing to review, and nothing is being written.
  bool get isClear => cards.isEmpty && !isWriting;
}

/// Whether any card of [module] was taught.
bool isStarted(View view, Fold fold, String module) {
  final taught = fold.taughtIds(view.subject);
  return view.cardsOf(module).any((row) => taught.contains(row.$1));
}

/// The gate before the module [before], or after the last one.
Gate gateOf(View view, Fold fold, int now, {String? before}) {
  Module? blocker;
  final cards = <String>[];
  var isWriting = false;
  var hasUntaught = false;
  for (final module in view.plan.modules) {
    if (module.id == before) break;
    if (module.status == .generating) {
      isWriting = true;
      continue;
    }
    if (!module.status.isOpen || !isUnlocked(view, module, fold)) continue;
    final mine = countedCards(view, module.id, fold);
    // The guard has its own order: what it refuses now, or what waits for
    // another subject, would keep a later module shut for good.
    final comesLater =
        view.refused.contains(module.id) || module.waiting.isNotEmpty;
    if (!comesLater && mine.any((row) => !row.$2.taught)) hasUntaught = true;
    final open = [
      for (final (id, state) in mine)
        if (state.taught && (!isReviewed(state) || state.unchecked)) id,
    ];
    if (open.isNotEmpty) blocker ??= module;
    cards.addAll(open);
  }
  cards.addAll([
    for (final id in dueNow(view, fold, now))
      if (!cards.contains(id)) id,
  ]);
  return Gate(
    blocker: blocker,
    cards: cards,
    isWriting: isWriting,
    hasUntaught: hasUntaught,
  );
}

/// The modules that a session may teach in.
Iterable<Module> teachableModules(View view, Fold fold) =>
    view.plan.modules.where(
      (module) =>
          (view.only.isEmpty || module.id == view.only) &&
          module.status.isOpen &&
          !view.refused.contains(module.id) &&
          isUnlocked(view, module, fold),
    );

/// The new cards that a session may open, without the gate and never [skip].
Iterable<Place> untaughtCards(View view, Fold fold, {String skip = ''}) sync* {
  final taught = fold.taughtIds(view.subject);
  for (final module in teachableModules(view, fold)) {
    if (module.waiting.isNotEmpty) continue;
    for (final (id, card) in view.cardsOf(module.id)) {
      if (!taught.contains(id) &&
          id != skip &&
          !isOut(card, fold.card(view.subject, id)) &&
          _isOpen(view, card, fold)) {
        yield (id, module);
      }
    }
  }
}

Place? _first(View view, Fold fold, int now, String skip) {
  final found = untaughtCards(view, fold, skip: skip).firstOrNull;
  if (found == null) return null;
  var ahead = const Gate();
  if (!isStarted(view, fold, found.$2.id)) {
    ahead = gateOf(view, fold, now, before: found.$2.id);
    if (ahead.hasUntaught && skip.isNotEmpty && ahead.cards.isEmpty) {
      // He skipped the last card of a module: it comes again before the next
      // module does.
      return _first(view, fold, now, '');
    }
  }
  if (view.retained.isHeld || !ahead.isClear) {
    throw _noCard(view, fold, now, ahead: ahead, isNewHeld: true);
  }
  return found;
}

int? _nextDue(View view, Fold fold) => [
  for (final module in view.plan.modules)
    for (final (_, state) in countedCards(view, module.id, fold))
      ?state.memory?.due.millisecondsSinceEpoch,
].fold<int?>(null, (least, due) => least == null ? due : min(least, due));

/// [isNewHeld]: there is a new card, so the due gate holds it too.
RequestError _noCard(
  View view,
  Fold fold,
  int now, {
  Gate? ahead,
  bool isNewHeld = false,
}) {
  final gate = ahead ?? gateOf(view, fold, now);
  final held = isNewHeld
      ? view.retained.besides(view.subject, gate.cards)
      : Retained.none;
  final more = {
    'subject_id': view.subject,
    'due_in_subject': dueNow(view, fold, now).length,
    'gate_cards': [...held.cards, ...gate.cards],
    'gate_unchecked': uncheckedOf(view, fold, gate.cards),
  };
  return held.isHeld
      ? retainedLeft(view.title, held, isWriting: gate.isWriting, more: more)
      : noCardLeft(
          view.title,
          module: gate.blocker,
          dueAt: _nextDue(view, fold),
          isWriting: gate.isWriting,
          now: now,
          more: more,
        );
}

/// The module whose review opens [module]; null when no review does.
Module? _toUnlock(View view, Module module, Fold fold) {
  if (!view.plan.isApproved || isUnlocked(view, module, fold)) return null;
  final need = view.plan.modules
      .where((one) => module.requires.contains(one.id))
      .where((one) => one.status != .mastered)
      .firstOrNull;
  return need?.status == .ready ? need : null;
}

/// The card [id] and its module, if it can be taught now.
///
/// [opened] is the module of the session that is open: it counts as started,
/// and the due gate, which is for the start of a session, holds nothing there.
Place explicitCard(
  View view,
  Fold fold,
  String id,
  int now, {
  String opened = '',
}) {
  final card = view.cards[id];
  if (card == null) {
    throw RequestError(
      .unknownCard,
      'unknown card ${reprOf(id)} in ${view.subject}',
    );
  }
  final module = view.plan.module(card.module);
  if (module == null) throw lockedCard(view, id, null, const Held());
  if (!module.status.isOpen ||
      !isUnlocked(view, module, fold) ||
      !_isOpen(view, card, fold)) {
    throw lockedCard(
      view,
      id,
      module,
      Held(need: _toUnlock(view, module, fold)),
    );
  }
  final isNew = !fold.card(view.subject, id).taught;
  if (isNew && module.waiting.isNotEmpty) {
    throw lockedCard(view, id, module, const Held());
  }
  // The guard holds only the first teaching; a taught card is always open.
  if (isNew && view.refused.contains(module.id)) {
    throw _noCard(view, fold, now);
  }
  final isBegun = module.id == opened || isStarted(view, fold, module.id);
  final ahead = isBegun
      ? const Gate()
      : gateOf(view, fold, now, before: module.id);
  final due = isNew && opened.isEmpty
      ? view.retained.besides(view.subject, ahead.cards)
      : Retained.none;
  if (due.isHeld || !ahead.isClear || ahead.hasUntaught) {
    throw lockedCard(
      view,
      id,
      module,
      Held(
        need: ahead.blocker,
        cards: [...due.cards, ...ahead.cards],
        dueAt: due.isHeld ? due.dueAt : _nextDue(view, fold),
        unchecked: uncheckedOf(view, fold, ahead.cards),
        retained: due.cards.length,
      ),
    );
  }
  return (id, module);
}

/// The card that a session teaches: [id] if it is open, else the next one, and
/// never [skip]. Throws a [RequestError] that says what to do instead.
String pickCard(View view, Fold fold, int now, {String? id, String skip = ''}) {
  if (id != null && id.isNotEmpty) {
    return explicitCard(view, fold, id, now).$1;
  }
  return _first(view, fold, now, skip)?.$1 ?? (throw _noCard(view, fold, now));
}
