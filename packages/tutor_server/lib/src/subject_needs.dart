/// The modules that wait for another subject: [Module.needs] says what it has
/// to teach first, [Module.waiting] what of that is open.
///
/// A subject or a module that is gone holds nothing: nobody is stuck on what
/// he cannot reach.
library;

import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/subject_store.dart';

/// The subject and the module of [ref]; no module for a whole subject.
(String subject, String module) splitNeed(String ref) =>
    switch (ref.split('/')) {
      [final subject, final module] => (subject, module),
      _ => (ref, ''),
    };

bool _isMet(Map<String, Plan> plans, String ref) {
  final (subject, module) = splitNeed(ref);
  return switch (plans[subject]) {
    null => true,
    final plan when module.isEmpty => plan.isCompleted,
    final plan => (plan.module(module)?.status ?? .mastered) == .mastered,
  };
}

bool _isSame(List<String> one, List<String> other) =>
    one.length == other.length &&
    one.indexed.every((row) => row.$2 == other[row.$1]);

/// Brings the `waiting` of each module up to date, and gives the subjects that
/// changed.
List<String> refreshNeeds(SubjectStore store) {
  final plans = {for (final name in store.subjects()) name: ?store.plan(name)};
  final changed = <String>[];
  for (final MapEntry(key: subject, value: plan) in plans.entries) {
    var hasMoved = false;
    for (final module in plan.modules) {
      final waiting = [
        for (final ref in module.needs)
          if (!_isMet(plans, ref)) ref,
      ];
      if (_isSame(waiting, module.waiting)) continue;
      module.waiting = waiting;
      hasMoved = true;
    }
    if (!hasMoved) continue;
    store.commit(subject, store.needMeta(subject), Change(plan: plan));
    changed.add(subject);
  }
  return changed;
}

/// From now on [module] of [subject] needs [ref].
void addNeed(SubjectStore store, String subject, String module, String ref) {
  final meta = store.needMeta(subject);
  final plan = store.plan(subject);
  final found = plan?.module(module);
  if (found == null) throw bad('$subject has no module $module');
  if (!found.needs.contains(ref)) {
    found.needs = [
      ...found.needs,
      ...refList([ref], 'needs'),
    ];
    store.commit(subject, meta, Change(plan: plan));
  }
  refreshNeeds(store);
}

/// Where a session starts when [error] refused it: the subject that this one
/// waits for, and why. Null when there is something to do here, or nowhere to
/// go.
(String subject, String why)? elsewhere(
  SubjectStore store,
  RequestError error,
) {
  final extra = error.extra;
  final here = extra['subject_id'];
  if (error.code != .noCardLeft ||
      here is! String ||
      extra['writing'] == true) {
    return null;
  }
  if (extra['gate_cards'] case [_, ...]) return null;
  final refs = store.plan(here)?.modules.expand((module) => module.waiting);
  final there = splitNeed(refs?.firstOrNull ?? '').$1;
  // A bad or archived id is not among them.
  if (there == here || !store.subjects().contains(there)) return null;
  String titleOf(String subject) => switch (store.meta(subject)?.title) {
    null || '' => subject,
    final title => title,
  };
  return (
    there,
    '${titleOf(here)} waits for ${titleOf(there)} first: this card is from it.',
  );
}
