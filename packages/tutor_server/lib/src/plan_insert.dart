/// Puts a new module before another one of an approved plan.
///
/// A flag can ask for more than one card can give: a topic to learn first. The
/// new module is empty and requires nothing, so the next sync opens it, and
/// the module of the flag requires it. The most modules of a draft is no limit
/// here. A subject that was finished is active again: he asked for more.
library;

import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/card_staging.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/subject_store.dart';

/// Puts the module [title] with its [summary] before the module [before] of
/// [subject]; gives its id.
///
/// [seen] are the modules that the asker was shown. One that came since may
/// already cover the ask, so then he has to look again.
String insertModule(
  Curriculum all,
  String subject, {
  required String before,
  required String title,
  required String summary,
  required Set<String> seen,
}) {
  final meta = all.subjects.needMeta(subject);
  final plan = all.subjects.plan(subject);
  if (plan == null || !plan.isApproved) {
    throw RequestError(.planConflict, '$subject has no approved plan');
  }
  final gained = [
    for (final one in plan.modules)
      if (!seen.contains(one.id)) one.title,
  ];
  if (gained.isNotEmpty) {
    throw RequestError(
      .planConflict,
      'the plan gained ${reprOf(gained)} meanwhile; ask again only if none '
      'covers it',
    );
  }
  final at = plan.modules.indexWhere((one) => one.id == before);
  if (at < 0) throw ArgumentError.value(before, 'before', 'no such module');
  final target = plan.modules[at];
  final name = oneLine(title);
  final added = Module(
    id: slugOf(
      name,
      taken: [for (final one in plan.modules) one.id],
      fallback: 'module',
    ),
    title: firstChars(name, maxTitle),
    summary: firstChars(oneLine(summary), maxSummary),
    depth: target.depth,
  );
  target.requires = [...target.requires, added.id];
  plan
    ..modules = [...plan.modules]
    ..modules.insert(at, added)
    ..history = [
      ...plan.history,
      {
        'rev': plan.rev,
        'comment': 'a flag asked for ${added.id} before $before',
        'at': all.clock(),
      },
    ];
  if (meta.status == .completed || meta.status == .reviewOnly) {
    meta.status = .active;
  }
  all.subjects.commit(subject, meta, Change(plan: plan));
  return added.id;
}
