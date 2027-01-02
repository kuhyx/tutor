/// The post-mortems of finished LeetCode units, made of the [TutorParts].
library;

import 'dart:io';

import 'package:tutor_server/src/postmortem/analysis.dart';
import 'package:tutor_server/src/postmortem/applier.dart';
import 'package:tutor_server/src/postmortem/approved.dart';
import 'package:tutor_server/src/postmortem/evidence.dart';
import 'package:tutor_server/src/postmortem/pm_progress.dart';
import 'package:tutor_server/src/postmortem/postmortem_watch.dart';
import 'package:tutor_server/src/postmortem/report.dart';
import 'package:tutor_server/src/postmortem/task_queue.dart';
import 'package:tutor_server/src/postmortem/trial.dart';
import 'package:tutor_server/src/program/parts.dart';

/// Each part once.
class PostmortemParts {
  /// Of [parts].
  new(this.parts);

  /// What is on this PC.
  final TutorParts parts;

  late final _reports = Reports(parts.postmortems, parts.docs);
  late final _applier = Applier(parts.editor, parts.store);

  /// Asks the model what went wrong.
  late final analyst = Analyst(
    parts.all,
    data: parts.data,
    evidence: Evidence(parts.rework, keyFile: parts.paths.keyFile),
    lessons: parts.lessons,
    coach: parts.coachProgram,
  );

  /// Runs each one that is due.
  late final watch = PostmortemWatch(
    analyst: analyst,
    applier: _applier,
    reports: _reports,
    progress: PostmortemProgress(
      parts.postmortems.progress,
      notify: desktopNotify(parts.environment),
      warn: parts.warn,
    ),
    tasks: TaskQueue(
      parts.postmortems.tasks,
      environment: parts.environment,
      warn: parts.warn,
    ),
    command: parts.command,
    now: secondsNow,
  );

  /// Tries one without a change.
  late final trial = Trial(
    analyst,
    parts.postmortems,
    program: [Platform.resolvedExecutable],
    environment: parts.environment,
  );

  /// Writes what kuhy approved.
  late final approved = ApprovedPart(_reports, _applier, now: secondsNow);
}
