/// Notices a finished unit, analyses it once and applies what it found.
///
/// A unit is due when the guard signed that it is finished and at least three
/// of its problems were in no earlier post-mortem. One that failed is not tried
/// again by itself: its mark stops it, and a task tells kuhy.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/postmortem/analysis.dart';
import 'package:tutor_server/src/postmortem/applier.dart';
import 'package:tutor_server/src/postmortem/evidence.dart';
import 'package:tutor_server/src/postmortem/pm_progress.dart';
import 'package:tutor_server/src/postmortem/proposal.dart';
import 'package:tutor_server/src/postmortem/report.dart';
import 'package:tutor_server/src/postmortem/task_queue.dart';
import 'package:tutor_server/src/relay/worker.dart';
import 'package:tutor_server/src/store.dart';

const _fewestNew = 3;

/// The code that finished the unit may not be on this PC yet: so many seconds
/// it waits for it, then it goes on without.
const int _codeWait = 24 * 3600;

/// How a round went.
enum PostmortemOutcome {
  /// No unit was due.
  idle,

  /// A post-mortem was made, so the cards changed.
  done,

  /// One failed.
  failed,
}

/// A finished unit and its next revision.
typedef DueUnit = ({FinishedUnit unit, int revision});

/// The post-mortems of one worker.
class PostmortemWatch {
  /// [command] runs the tutor in a shell: the tasks for kuhy name it.
  const new({
    required this.analyst,
    required this.applier,
    required this.reports,
    required this.progress,
    required this.tasks,
    required this.command,
    required this.now,
  });

  /// Makes the analysis.
  final Analyst analyst;

  /// Changes the cards.
  final Applier applier;

  /// The signed reports.
  final Reports reports;

  /// Shows what runs.
  final PostmortemProgress progress;

  /// For the todo app.
  final TaskQueue tasks;

  /// As `tutor`.
  final String command;

  /// The time in seconds.
  final double Function() now;

  /// The first unit that is due.
  DueUnit? due() {
    for (final unit in analyst.evidence.finished()) {
      final seen = reports.seen(unit.subject, unit.unit);
      if (unit.solves.toSet().difference(seen).length < _fewestNew) continue;
      final revision = reports.of(unit.subject, unit.unit).length + 1;
      if (reports.files.failed(unit.unit, revision).existsSync()) continue;
      if (now() - unit.at < _codeWait &&
          !unit.solves.every(analyst.evidence.hasCode)) {
        continue;
      }
      return (unit: unit, revision: revision);
    }
    return null;
  }

  void _markFailed(DueUnit owed, String why) {
    final (:unit, :revision) = owed;
    reports.files.failed(unit.unit, revision)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(pythonJsonEncode({'rev': revision, 'error': why}));
    tasks.add(
      'failed-${unit.unit}-$revision',
      failureTitle(unit.unit),
      failureText(unit.unit, revision, why, command: command),
    );
  }

  /// Analyses and applies [owed], and writes all of it down; what was applied.
  Future<Json> perform(DueUnit owed) async {
    final (:unit, :revision) = owed;
    // Before anything changes: the guard pays only for a theory that became
    // open after this moment.
    final at = analyst.all.clock() / 1000;
    final analysis = await analyst.analyse(unit);
    progress.stage(.applying, now());
    final applied = await applier.apply(analysis, revision);
    progress.stage(.saving, now());
    final entry = {
      ...analysis,
      'rev': revision,
      'at': at,
      'applied': applied,
      'earlier': reports.besides(unit.unit),
    };
    reports
      ..add(unit.subject, unit.unit, entry)
      ..addRevision(unit, revision, at);
    analyst.lessons.add(unit.subject, {
      'unit': unit.unit,
      'rev': revision,
      'at': at,
      ...analysis['lessons']! as Json,
    });
    tasks.add(
      'apply-${unit.unit}-$revision',
      approvalTitle(unit.unit),
      approvalText(entry, command: command),
    );
    return applied;
  }

  /// One round: files the tasks, makes the post-mortem that is due, and files
  /// again.
  Future<PostmortemOutcome> tick() async {
    await tasks.flush();
    final owed = due();
    if (owed == null) return .idle;
    await progress.start(owed.unit, owed.revision, now());
    var outcome = PostmortemOutcome.done;
    try {
      final applied = await perform(owed);
      await progress.finish(now(), applied: applied);
    } on Object catch (error) {
      final why = '$error';
      analyst.all.warn('post-mortem of ${owed.unit.unit} failed: $why');
      _markFailed(owed, why);
      await progress.finish(now(), error: why);
      outcome = .failed;
    }
    await tasks.flush();
    return outcome;
  }

  /// The job of the worker; none if [environment] has
  /// `TUTOR_POSTMORTEM_WORK=off`. It lets a reply go first ([isBusy]), and
  /// [sync] shows the phone what changed.
  List<RelayJob> jobs(
    Map<String, String> environment, {
    required bool Function() isBusy,
    required Future<void> Function() sync,
  }) => environment['TUTOR_POSTMORTEM_WORK'] == 'off'
      ? const []
      : [
          (
            name: 'the post-mortems',
            every: const Duration(minutes: 1),
            isLater: true,
            run: () async {
              if (!isBusy() && await tick() == .done) await sync();
            },
          ),
        ];

  /// Takes the marks of the failures of [unit] away, so that the next round
  /// tries again; how many there were.
  int retry(String unit) {
    final folder = reports.files.failed(unit, 1).parent;
    final marks = [
      if (folder.existsSync())
        for (final file in folder.listSync().whereType<File>())
          if (file.path.split('/').last.startsWith('$unit-') &&
              file.path.endsWith('.json'))
            file,
    ];
    for (final mark in marks) {
      mark.deleteSync();
    }
    return marks.length;
  }
}
