/// Writes a module or a plan again when the outage that failed it is over.
///
/// Cards are never written by the local model, so without this a module stays
/// failed until he presses Retry. Each one gets one more try per usual outage:
/// one that the log of the outages missed cannot keep the server busy.
library;

import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/plan_requests.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';

final Set<String> _outages = {
  for (final one in const <ErrorKind>[
    .claudeLimit,
    .claudeOverloaded,
    .claudeNetwork,
    .claudeLogin,
  ])
    one.wire,
};

/// A module of a subject; an empty module is the plan of the subject.
typedef BuildUnit = (String subject, String module);

/// Finds what an outage failed.
class OutageRetry {
  /// In the subjects of [all], with the outages of [log].
  new(this.all, this.log);

  /// The subjects.
  final Curriculum all;

  /// The outages.
  final OutageLog log;

  final Map<BuildUnit, double> _last = {};

  bool _isDue(BuildUnit unit, double now) {
    final last = _last[unit];
    return last == null || now - last > usualOutage;
  }

  /// Has the failed modules written again, at [now] in unix seconds.
  List<BuildUnit> modules(double now) {
    if (log.current(now) != null) return [];
    final again = <BuildUnit>[];
    for (final subject in all.subjects.subjects()) {
      final meta = all.subjects.needMeta(subject);
      final plan = all.subjects.plan(subject);
      if (plan == null || !plan.isApproved) continue;
      final due = [
        for (final one in plan.modules)
          if (one.status == ModuleStatus.failed &&
              _outages.contains(one.errorKind) &&
              _isDue((subject, one.id), now))
            one,
      ];
      if (due.isEmpty) continue;
      for (final module in due) {
        module
          ..status = .generating
          ..error = null
          ..errorKind = null;
        _last[(subject, module.id)] = now;
        again.add((subject, module.id));
      }
      all.subjects.commit(subject, meta, Change(plan: plan));
    }
    return again;
  }

  bool _hasFailedPlan(String subject) {
    final meta = all.subjects.meta(subject);
    return meta != null &&
        meta.status == .failed &&
        _outages.contains(meta.errorKind) &&
        meta.goal.isNotEmpty;
  }

  /// The subjects whose plan has to be drafted again, at [now] in unix seconds.
  List<BuildUnit> plans(double now) {
    if (log.current(now) != null) return [];
    final again = [
      for (final subject in all.subjects.subjects())
        if (_hasFailedPlan(subject) && _isDue((subject, ''), now))
          (subject, ''),
    ];
    for (final unit in again) {
      _last[unit] = now;
    }
    return again;
  }

  /// Drafts the plan of [subject] again; null when he did so meanwhile.
  Future<Json?> redraft(String subject) async => _hasFailedPlan(subject)
      ? await PlanRequests(all)
            .draft(subject, all.subjects.needMeta(subject).goal)
      : null;
}
