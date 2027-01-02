/// The two refusals of a card, `no_card_left` and `locked`: the subject by its
/// title, and what to do next (`DOCS-contract.md`, part 4).
///
/// `next` in the answer is `review_module`, `reviews_due` or `none`, and
/// `gate_cards` are the cards to review first, which the app opens at once.
/// Those of other subjects come first there, as `subject/card`.
library;

import 'package:tutor_server/src/learning_fold.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/retained.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_rules.dart';
import 'package:tutor_server/src/subject_store.dart';

const _reviewModule = 'review_module';
const _reviewsDue = 'reviews_due';
const _none = 'none';
const _writing = " and the next module's cards are still being written";

/// [ms] as local `YYYY-MM-DD HH:MM`.
String _when(int ms) =>
    DateTime.fromMillisecondsSinceEpoch(ms)
        .toIso8601String()
        .substring(0, 16)
        .replaceFirst('T', ' ');

/// The cards of the subject in the queue at [now], in the order of the plan.
List<String> dueNow(View view, Fold fold, int now) => [
  for (final (id, card) in inPlanOrder(view.cards, view.plan))
    if (dueOf(card, fold.card(view.subject, id)) case final due?
        when due <= now)
      id,
];

String _nameOf(String title) => title.isEmpty ? 'This subject' : title;

String _dueStep(int count) =>
    'review the $count due ${count == 1 ? 'card' : 'cards'}';

/// There is no card to teach.
///
/// [module] is taught but not reviewed; without one [dueAt] is the next review.
/// [isWriting]: the cards of a module are being written now.
RequestError noCardLeft(
  String title, {
  required Module? module,
  required int? dueAt,
  required bool isWriting,
  required int now,
  Json more = const {},
}) {
  final name = _nameOf(title);
  final tail = isWriting ? _writing : '';
  final (Json step, String message) = switch ((module, dueAt)) {
    (final module?, _) => (
      {
        'next': _reviewModule,
        'module': module.id,
        'module_title': module.title,
      },
      '$name — all cards of “${module.title}” are taught. '
          'Review them to open the next module.',
    ),
    (_, final due?) => (
      {'next': _reviewsDue, 'due_at': due},
      '$name — every open card is taught$tail. '
          '${due <= now ? 'Reviews are due now.' : 'The next review is due '
                    '${_when(due)}.'}',
    ),
    _ => ({'next': _none}, '$name — no card is open right now$tail.'),
  };
  return RequestError(
    .noCardLeft,
    message,
    extra: {'subject_title': title, 'writing': isWriting, ...step, ...more},
  );
}

/// There is a new card, but [held] comes first.
RequestError retainedLeft(
  String title,
  Retained held, {
  required bool isWriting,
  Json more = const {},
}) => RequestError(
  .noCardLeft,
  '${_nameOf(title)} — ${_dueStep(held.cards.length)} first.',
  extra: {
    'subject_title': title,
    'writing': isWriting,
    'next': _reviewsDue,
    'due_at': held.dueAt,
    'retained_due': held.cards.length,
    ...more,
  },
);

/// Why a card that he asked for has to wait.
class Held {
  /// Nothing that he can do now.
  const new({
    this.need,
    this.cards,
    this.dueAt,
    this.unchecked = const [],
    this.retained = 0,
  });

  /// The module to review first.
  final Module? need;

  /// The cards to review first; null when no gate says so.
  final List<String>? cards;

  /// When the earliest of [cards] is due.
  final int? dueAt;

  /// Those of [cards] that only Claude's check passes.
  final List<String> unchecked;

  /// How many of [cards], the first ones, are of the due gate.
  final int retained;
}

/// Those of [cards] that were read without Claude and not checked yet.
List<String> uncheckedOf(View view, Fold fold, List<String> cards) => [
  for (final id in cards)
    if (fold.card(view.subject, id).unchecked) id,
];

/// The card [id] of [module] cannot be taught yet, because of [held].
RequestError lockedCard(View view, String id, Module? module, Held held) {
  final name = _nameOf(view.title);
  final due = {'next': _reviewsDue, 'due_at': held.dueAt};
  final (Json step, String message) = switch ((module, held)) {
    (null, _) => (
      {},
      '$id is locked: its module or required cards are not done',
    ),
    (final module?, Held(:final retained)) when retained > 0 => (
      {...due, 'retained_due': retained},
      '$name — “${module.title}” waits: ${_dueStep(retained)} first.',
    ),
    (final module?, Held(:final need?)) => (
      {'next': _reviewModule, 'module': need.id, 'module_title': need.title},
      '$name — “${module.title}” opens once “${need.title}” is reviewed.',
    ),
    (final module?, Held(cards: [_, ...])) => (
      due,
      '$name — “${module.title}” opens once the due reviews are done.',
    ),
    (final module?, Held(cards: [])) => (
      {},
      '$name — “${module.title}” opens once earlier modules are taught.',
    ),
    _ => ({}, '$id is locked: its module or required cards are not done'),
  };
  return RequestError(
    .locked,
    message,
    extra: {
      'subject_id': view.subject,
      'subject_title': view.title,
      'next': _none,
      if (held.cards case final cards?) ...{
        'gate_cards': cards,
        'gate_unchecked': held.unchecked,
      },
      ...step,
    },
  );
}
