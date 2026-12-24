/// What a review run shows: the due queue (all subjects, or one; the
/// finished subjects' cards first, or only them), a module's cards not yet
/// passed, a module's due cards, and the module gate's cards (`gate_cards`,
/// curriculum §6), from the folded event log.
/// The module and gate lists pull the log first, so a card taught on another
/// device a minute ago is in, and one rated Good since never comes back.
library;

import 'dart:developer';

import 'package:tutor/home/catalog.dart';
import 'package:tutor/log/event_log.dart';
import 'package:tutor/log/fsrs_fold.dart';
import 'package:tutor/model/card.dart';
import 'package:tutor/progress/card_progress.dart';
import 'package:tutor/util/load_steps.dart';

/// One card to review.
class ReviewItem {
  /// Creates the item.
  const new({
    required this.subject,
    required this.subjectTitle,
    required this.cardId,
    required this.card,
  });

  /// Subject id.
  final String subject;

  /// Subject title.
  final String subjectTitle;

  /// Card id.
  final String cardId;

  /// The card as shown.
  final StudyCard card;
}

/// The module gate's review (curriculum §6): [items] of [subject], titled
/// [title]; it ends by itself once every card is passed.
class GateReview {
  /// Creates the review.
  const new({required this.subject, required this.items, this.title});

  /// Subject id.
  final String subject;

  /// The cards to pass ([gateItems]).
  final List<ReviewItem> items;

  /// The module (or subject) name for the app bar.
  final String? title;
}

/// The retained subjects (the retained gate, `DOCS-contract-retained.md`):
/// the finished ones (`completed`, every module mastered). Their due cards
/// lead the queue, and the worker opens no new card while one is due.
Set<String> retainedSubjects(Iterable<SubjectData> subjects) => {
  for (final s in subjects)
    if (s.meta.retained) s.id,
};

/// Builds the due queue across all subjects, or only [subject]'s (a
/// Review button inside a subject never mixes in another subject's cards),
/// or with [retainedOnly] only the finished subjects' (Home's retained
/// button). The finished subjects' cards come first.
Future<List<ReviewItem>> dueItems({
  required Catalog catalog,
  required EventLog events,
  required DateTime now,
  String? subject,
  bool retainedOnly = false,
}) async {
  final subjects = await catalog.cached();
  final infos = cardInfos(subjects.values);
  final retained = retainedSubjects(subjects.values);
  final queue = reviewQueue(
    await _folded(events, infos),
    infos,
    now,
    retained: retained,
  );
  return [
    for (final due in queue)
      if ((subject == null || due.key.startsWith('$subject/')) &&
          (!retainedOnly || retained.contains(subjectOf(due.key))))
        ?_item(subjects, due.key),
  ];
}

/// Every taught card of [module] not yet passed (no Good or Easy since it
/// was last taught), due or not, in module order (the module review);
/// flagged and suspended cards are left out, as in [dueItems].
Future<List<ReviewItem>> moduleItems({
  required Catalog catalog,
  required EventLog events,
  required ModuleRef module,
}) async {
  await _pull(events);
  final subjects = await catalog.cached();
  final s = subjects[module.subject];
  if (s == null) return const [];
  final folded = await _folded(events, cardInfos(subjects.values));
  return [
    for (final MapEntry(key: id, value: card) in s.cardsOf(module.module))
      if (!card.suspended &&
          folded.scheduled.containsKey('${s.id}/$id') &&
          !folded.reviewed.contains('${s.id}/$id') &&
          !folded.flagged.contains('${s.id}/$id'))
        ?_item(subjects, '${s.id}/$id'),
  ];
}

/// The cards of [module] that are in the due queue at [now] ([dueItems]'s
/// rule: taught, `due <= now`, not flagged, not suspended), in module order,
/// whether or not they were passed before: exactly the cards the signed
/// `review_due.json` counts as due (`DOCS-contract-review-due.md`).
Future<List<ReviewItem>> moduleDueItems({
  required Catalog catalog,
  required EventLog events,
  required ModuleRef module,
  required DateTime now,
}) async {
  await _pull(events);
  final subjects = await catalog.cached();
  final s = subjects[module.subject];
  if (s == null) return const [];
  final infos = cardInfos(subjects.values);
  final queue = reviewQueue(await _folded(events, infos), infos, now);
  final due = {for (final d in queue) d.key};
  return [
    for (final id in s.cardsOf(module.module).map((e) => e.key))
      if (due.contains('${s.id}/$id')) ?_item(subjects, '${s.id}/$id'),
  ];
}

/// The module gate's review: [cards] (the worker's `gate_cards` of
/// [subject], its order; a `subject/card` key is another subject's card,
/// the retained gate's) minus the ones the newest log shows passed and
/// not due at [now] (rated since the worker answered); unknown, flagged and
/// suspended cards are left out.
///
/// The worker decides from the newest cards, this device from its cached
/// catalog, which an open Session refreshes only for its own subject. So a
/// card the cache leaves out is looked up again in a fresh copy first: a
/// card flagged here and rewritten on the PC since (a new rev, so the flag
/// no longer counts) held every next card while nothing opened (kuhy,
/// 2026-12-24).
Future<List<ReviewItem>> gateItems({
  required Catalog catalog,
  required EventLog events,
  required String subject,
  required List<String> cards,
  required DateTime now,
}) async {
  await _pull(events);
  final all = await events.all();
  final keys = [
    for (final id in cards)
      if (id.contains('/')) id else '$subject/$id',
  ];
  var subjects = await catalog.cached();
  var infos = cardInfos(subjects.values);
  var folded = fold(all, infos);
  bool leftOut(String key) =>
      (infos[key]?.suspended ?? true) || folded.flagged.contains(key);
  final stale = {
    for (final key in keys)
      if (leftOut(key)) subjectOf(key),
  };
  if (stale.isNotEmpty) {
    subjects = {...subjects, ...await _fresh(catalog, stale)};
    infos = cardInfos(subjects.values);
    folded = fold(all, infos);
  }
  bool open(String key) {
    final memory = folded.scheduled[key];
    if (memory == null || leftOut(key)) return false;
    return !folded.reviewed.contains(key) || !memory.due.isAfter(now);
  }

  return [
    for (final key in keys)
      if (open(key)) ?_item(subjects, key),
  ];
}

// Subjects [ids] as they are now; one that cannot be read (offline) is left
// out, so its cached copy still serves.
Future<Map<String, SubjectData>> _fresh(
  Catalog catalog,
  Set<String> ids,
) async {
  final found = <String, SubjectData>{};
  for (final id in ids) {
    try {
      if (await catalog.fetch(id) case final s?) found[id] = s;
    } on Exception catch (error) {
      log('subject $id not refreshed', level: 800, error: error);
    }
  }
  return found;
}

// What the kept answers say about [infos].
Future<FoldResult> _folded(EventLog events, Map<String, CardInfo> infos) async {
  final all = await events.all();
  LoadTrack.current?.at(LoadStep.replay);
  return fold(all, infos);
}

// The newest events of every device; offline, the cached log still serves.
Future<void> _pull(EventLog events) async {
  try {
    await events.pull();
  } on Exception catch (error) {
    log('review pull failed; using the cached log', level: 800, error: error);
  }
}

ReviewItem? _item(Map<String, SubjectData> subjects, String key) {
  final slash = key.indexOf('/');
  final s = subjects[key.substring(0, slash)];
  final card = s?.cards[key.substring(slash + 1)];
  if (s == null || card == null) return null;
  return ReviewItem(
    subject: s.id,
    subjectTitle: s.meta.title,
    cardId: key.substring(slash + 1),
    card: card,
  );
}
