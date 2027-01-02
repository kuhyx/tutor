/// The minutes of a subject on the active focus project count as work on it.
library;

import 'package:focus_project/focus_project.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/unit_credit.dart';

/// A [FocusBeat] into [projects]. The minutes are paid when it runs, so
/// whatever fails goes to [warn] only.
FocusBeat focusBeat(
  FocusProjects projects, {
  required void Function(String) warn,
}) => (subject, {required now, required at}) async {
  try {
    final project = projects.active(dayOfSeconds(now)!);
    if (project == null || !project.subjects.contains(subject)) return;
    await projects.recordActivity(
      'tutor',
      'heartbeat',
      at: DateTime.fromMicrosecondsSinceEpoch((at * 1e6).round()),
    );
  } on Object catch (error) {
    warn('focus heartbeat for $subject skipped: $error');
  }
};
