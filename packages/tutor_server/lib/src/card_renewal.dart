/// Repairs a module whose cards drifted off its topic.
///
/// The cards that he was never taught go through the gate again: on topic, and
/// best placed in this module. Those that it refuses are suspended, never
/// deleted, and the module waits for new ones. A card that he was taught always
/// stays: his answers belong to it.
library;

import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/plan_scope.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/source_judge.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';
import 'package:tutor_server/src/wiki.dart';

const _done = <ModuleStatus>{.ready, .mastered, .failed};

Scope _scopeOf(Curriculum all, String subject, String id) {
  // The fold of a hidden subject has no taught card that could stay.
  if (all.archived().contains(subject)) {
    throw bad('$subject is archived; unarchive it first');
  }
  final plan = all.subjects.plan(subject);
  final module = plan?.module(id);
  if (plan == null || !plan.isApproved || module == null) {
    throw bad('$subject/$id is not a module of an approved plan');
  }
  if (!_done.contains(module.status)) {
    final wanted = [for (final one in _done) one.name].join('/');
    throw bad('$subject/$id is ${module.status.name}, not $wanted');
  }
  return Scope(all.subjects.needMeta(subject), module, plan);
}

void _suspend(Curriculum all, String subject, String id, List<String> gone) {
  // The files again: the server may have written meanwhile.
  final meta = all.subjects.needMeta(subject);
  final plan = all.subjects.plan(subject);
  final module = plan?.module(id);
  if (module == null) throw bad('$subject/$id vanished');
  final cards = all.subjects.cards(subject);
  for (final one in gone) {
    cards[one]!.isSuspended = true;
  }
  module
    ..status = .generating
    ..error = null
    ..errorKind = null
    ..cards = cards.values
        .where((one) => one.module == id && !one.isSuspended)
        .length;
  all.subjects.commit(subject, meta, Change(plan: plan, cards: cards));
}

/// Suspends the cards of the module [id] that the gate refuses, and has the
/// server write others.
Future<Json> renewCards(Curriculum all, String subject, String id) async {
  final scope = _scopeOf(all, subject, id);
  final taught = all.fold().taughtIds(subject);
  final cards = all.subjects.cards(subject);
  final live = {
    for (final MapEntry(:key, value: card) in cards.entries)
      if (card.module == id && !card.isSuspended) key: card,
  };
  final judged = {...live}..removeWhere((key, _) => taught.contains(key));
  final (:kept, :problems) = await gateCards(
    all.models.repeat,
    scope,
    judged,
    titles: {
      for (final card in judged.values)
        card.source: wikiArticle(card.source)?.$2 ?? card.source,
    },
    known: cardsUpTo(scope.plan, scope.module, cards, {...judged.keys}),
  );
  final gone = [...judged.keys.where((key) => !kept.containsKey(key))];
  _suspend(all, subject, id, gone);
  return {
    'suspended': gone,
    'why': problems,
    'kept': [...kept.keys],
    'taught': [...live.keys.where(taught.contains)],
  };
}
