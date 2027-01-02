/// Has the cards of a locked module written before it opens.
///
/// He names the modules, or the server keeps one module in stock for each
/// subject that he studied this week: when the limit of Claude is used up he
/// can read cards that are written. The module gets its cards like any other,
/// and stays locked until what it requires is mastered.
library;

import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/plan_requests.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';

const int _weekMs = 7 * 24 * 3600 * 1000;

List<Module> _chosen(Plan plan, Object? wanted) {
  if (wanted == 'all') {
    return [
      for (final one in plan.modules)
        if (one.status == .locked && !one.isPregenerated) one,
    ];
  }
  final ids = idList(wanted, 'modules');
  if (ids.isEmpty) {
    throw bad('modules must name at least one module, or be "all"');
  }
  final unknown = [...ids.where((id) => plan.module(id) == null)];
  if (unknown.isNotEmpty) throw bad('unknown modules: ${reprOf(unknown)}');
  final chosen = [...plan.modules.where((one) => ids.contains(one.id))];
  final done = [
    for (final one in chosen)
      if (one.isPregenerated && one.status == .locked) one.id,
  ];
  if (done.isNotEmpty) {
    throw bad(
      'already pre-generated (edit their cards instead): ${reprOf(done)}',
    );
  }
  final open = [
    for (final one in chosen)
      if (one.status != .locked) '${one.id} is ${one.status.name}',
  ];
  if (open.isEmpty) return chosen;
  throw bad('only locked modules can be pre-generated: ${open.join('; ')}');
}

/// Marks the modules that [body] names, or `all`; gives their ids as `queued`.
Json writeAhead(Curriculum all, Json body) {
  final subject = subjectIn(body);
  final meta = all.subjects.needMeta(subject);
  final plan = all.subjects.plan(subject);
  if (plan == null || !plan.isApproved) {
    throw RequestError(
      .planConflict,
      "$subject's plan is not approved; approve it first",
    );
  }
  final chosen = _chosen(plan, body['modules']);
  for (final module in chosen) {
    module
      ..status = .generating
      ..isPregenerated = true
      ..error = null
      ..errorKind = null;
  }
  if (chosen.isNotEmpty) {
    all.subjects.commit(subject, meta, Change(plan: plan));
  }
  return {
    'queued': [for (final one in chosen) one.id],
  };
}

/// The module to write ahead; null when one is in stock or being written, or
/// when there is none.
///
/// Only the first locked module counts: one that has cards makes no other.
String? _nextModule(Plan plan, Iterable<CardRecord> cards) {
  if (plan.modules.any(
    (one) => one.status == .generating || one.isPregenerated,
  )) {
    return null;
  }
  final first = plan.modules.where((one) => one.status == .locked).firstOrNull;
  return first == null || cards.any((card) => card.module == first.id)
      ? null
      : first.id;
}

/// Marks a module for each subject that he studied in the week before [now]
/// (in ms); gives the pairs of subject and module.
List<(String, String)> keepStock(Curriculum all, int now) {
  final studied = {
    for (final event in all.log.read())
      if ((event['k'] == 'review' || event['k'] == 'taught') &&
          event['at']! as int >= now - _weekMs)
        event['s'],
  };
  final picked = <(String, String)>[];
  for (final subject in all.subjects.subjects()) {
    final plan = all.subjects.plan(subject);
    if (!studied.contains(subject) || plan == null || !plan.isApproved) {
      continue;
    }
    final module = _nextModule(plan, all.subjects.cards(subject).values);
    if (module != null) picked.add((subject, module));
  }
  for (final (subject, module) in picked) {
    writeAhead(all, {
      'subject': subject,
      'modules': [module],
    });
  }
  return picked;
}
