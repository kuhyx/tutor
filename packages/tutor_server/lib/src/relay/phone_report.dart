/// Whether the phone is ready for a trip, for the `phone:*` duties of the
/// active interview project.
///
/// Only the relay can count the due cards and sees when the phone was last
/// there, so it reports `{plan, due, seen_ms}` as evidence `phone_check` and
/// lets the projects judge it. When it cannot see the phone it says 0, so that
/// the check fails rather than passes.
library;

import 'package:focus_project/focus_project.dart';
import 'package:python_compat/python_compat.dart';
import 'package:rtdb_relay_dart/rtdb_relay_pc.dart'
    show RtdbError, describeError;
import 'package:tutor_server/src/no_card.dart';
import 'package:tutor_server/src/relay/day_plan.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/relay/worker.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/subject_rules.dart';

const double _longestWait = 360;
const double _shortestWait = 60;
const double _appendEvery = 1800;
const int _dayMs = 24 * 3600 * 1000;

/// What the verdict hangs on: `seen_ms` itself changes all the time.
typedef _Facts = ({bool hasPlan, bool isDue, bool isSeen});

/// Reports for the interview that is active.
class PhoneReport {
  /// Into [projects].
  new(this.parts, this.projects);

  /// Those of the relay.
  final RelayParts parts;

  /// Where the evidence goes.
  final FocusProjects projects;

  bool _isPoked = true;
  double _ranAt = 0;
  ({String project, double at, _Facts facts})? _last;

  /// Asks for a report soon: a request was served.
  void poke() => _isPoked = true;

  /// Looks often whether a report is due, and makes it at most once a minute.
  late final RelayJob job = (
    name: 'the phone check',
    every: const Duration(seconds: 5),
    isLater: false,
    run: _look,
  );

  Future<void> _look() async {
    final waited = parts.now() - _ranAt;
    if (waited < (_isPoked ? _shortestWait : _longestWait)) return;
    _isPoked = false;
    _ranAt = parts.now();
    await tick();
  }

  /// One report, if it says something new.
  Future<void> tick() async {
    final now = parts.now();
    final today = dayOfSeconds(now)!;
    final project = projects.active(today);
    if (project == null || project.kind != interviewKind) return;
    final ms = (now * 1000).truncate();
    final seen = await _seenMs();
    final hasPlan = DayPlan.of(
      parts.engine.store.root,
      '$today',
      parts.log,
    ).steps.isNotEmpty;
    final due = _dueOf(project, ms);
    final facts = (
      hasPlan: hasPlan,
      isDue: due > 0,
      isSeen: ms - seen <= _dayMs,
    );
    final stamp = DateTime.fromMicrosecondsSinceEpoch((now * 1e6).round());
    if (!_isOld(project.id, now, facts)) {
      projects.recordEvidence(
        project.id,
        'phone',
        'phone_check',
        value: {'plan': hasPlan, 'due': due, 'seen_ms': seen},
        now: stamp,
      );
      _last = (project: project.id, at: now, facts: facts);
    }
    projects.runChecks(project.id, now: stamp);
  }

  bool _isOld(String project, double now, _Facts facts) => switch (_last) {
    null => false,
    final last =>
      last.project == project &&
          last.facts == facts &&
          now - last.at < _appendEvery,
  };

  /// When an Android phone was last there; 0 when none was.
  Future<int> _seenMs() async {
    final Object? clients;
    try {
      clients = await parts.tree.get('presence/clients');
    } on RtdbError catch (error) {
      parts.log('WARNING', 'the phone is not visible: ${describeError(error)}');
      return 0;
    }
    final seen = [
      if (clients is Map)
        for (final client in clients.values)
          if (client case {'platform': 'android', 'seen': final int seen}) seen,
    ]..sort();
    if (seen.isEmpty) parts.log('WARNING', 'no phone was ever here');
    return seen.lastOrNull ?? 0;
  }

  /// The due reviews of the subjects of [project].
  int _dueOf(Project project, int ms) {
    if (project.subjects.isEmpty) return 0;
    final all = parts.engine.all;
    final fold = all.fold();
    var due = 0;
    for (final subject in project.subjects) {
      try {
        final plan = all.subjects.plan(subject);
        if (plan == null) continue;
        final view = View(subject, plan, all.subjects.cards(subject));
        due += dueNow(view, fold, ms).length;
      } on RequestError catch (error) {
        parts.log('WARNING', 'the phone check: $error');
      }
    }
    return due;
  }
}
