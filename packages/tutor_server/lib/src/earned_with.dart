/// What a day earns, with the focus project of that day.
library;

import 'package:earned_time/earned_time.dart' show EarnedTime;
import 'package:earned_time/earned_time.dart' as earned show FocusProject;
import 'package:focus_project/focus_project.dart' show FocusProjects;

/// The earners while [projects] may stand in for some of them.
EarnedTime earnedWith(FocusProjects projects) => EarnedTime(
  focus: (day) => switch (projects.active(day)) {
    null => null,
    final project => earned.FocusProject(
      start: project.start,
      dailyMinutes: project.dailyOn(day),
      replaces: project.replaces.toSet(),
    ),
  },
  log: projects.log,
);
