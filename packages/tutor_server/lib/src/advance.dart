/// Moves the approved subjects forward after the log changed.
///
/// It writes the status of each module, and gives the modules whose cards have
/// to be written. It writes no card itself: that takes Claude minutes. After a
/// restart [pendingModules] gives them again.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/learning_fold.dart';
import 'package:tutor_server/src/module_rows.dart';
import 'package:tutor_server/src/subject_needs.dart';
import 'package:tutor_server/src/subject_rules.dart';
import 'package:tutor_server/src/subject_store.dart';

/// The modules whose cards are to be written.
List<ModuleRef> pendingModules(SubjectStore store) => [
  for (final subject in store.subjects())
    if (store.plan(subject) case final plan? when plan.isApproved)
      for (final module in plan.modules)
        if (module.status == .generating) (subject, module.id),
];

/// Whether [subject] changed, and was written.
bool _advance(SubjectStore store, String subject, Fold fold) {
  final meta = store.needMeta(subject);
  final plan = store.plan(subject);
  if (plan == null || !plan.isApproved) return false;
  final before = pythonJsonEncode(plan.toJson());
  advanceStatuses(View(subject, plan, store.cards(subject)), fold);
  final isFinished = meta.status == .active && plan.isCompleted;
  if (isFinished) meta.status = .completed;
  if (!isFinished && pythonJsonEncode(plan.toJson()) == before) return false;
  store.commit(subject, meta, Change(plan: plan));
  return true;
}

/// Brings every subject up to date with [fold]. Gives those that changed, and
/// the modules whose cards are to be written.
({List<String> changed, List<ModuleRef> generate}) advanceAll(
  SubjectStore store,
  Fold fold,
) {
  final changed = {...refreshNeeds(store)};
  for (final subject in store.subjects()) {
    if (_advance(store, subject, fold)) changed.add(subject);
  }
  // A module that was mastered just now opens what needs it.
  for (final subject in refreshNeeds(store)) {
    _advance(store, subject, fold);
    changed.add(subject);
  }
  return (
    changed: changed.toList()..sort(compareByCodePoint),
    generate: pendingModules(store),
  );
}
