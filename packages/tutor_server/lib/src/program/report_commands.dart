/// The commands that show what is known, and those of the post-mortems.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/carry.dart';
import 'package:tutor_server/src/file_mode.dart';
import 'package:tutor_server/src/forecast.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/module_rows.dart';
import 'package:tutor_server/src/module_state.dart';
import 'package:tutor_server/src/module_status.dart';
import 'package:tutor_server/src/postmortem/pm_files.dart';
import 'package:tutor_server/src/postmortem/shown.dart';
import 'package:tutor_server/src/program/parts.dart';
import 'package:tutor_server/src/program/postmortems.dart';
import 'package:tutor_server/src/program/tutor_command.dart';
import 'package:tutor_server/src/review_due.dart';

/// `forecast`.
class ForecastCommand extends TutorCommand {
  /// At [place].
  new(super.place) : super(folder: null) {
    argParser
      ..addOption(
        'days',
        defaultsTo: '$forecastDays',
        help: 'so many days after today',
      )
      ..addOption('sim', help: '±N[@YYYY-MM-DD]: N minutes more');
  }

  @override
  String get name => 'forecast';

  @override
  String get description => 'Show the minutes that each coming day asks for.';

  @override
  Future<int> act() async {
    final today = dayAt(secondsNow());
    final paid = PaidDays.of(parts.ledger.paid());
    final forecast = Forecast.of(paid, today, numberOf('days'));
    final Simulation? simulation;
    try {
      simulation = switch (textOf('sim')) {
        final said? when said.isNotEmpty => parseSimulation(said, today),
        _ => null,
      };
    } on FormatException catch (error) {
      usageException(error.message);
    }
    forecastLines(forecast.walk(simulation)).forEach(say);
    return 0;
  }
}

/// `module-state SUBJECT`.
class ModuleStateCommand extends TutorCommand {
  /// At [place].
  new(super.place);

  @override
  String get name => 'module-state';

  @override
  String get description => 'Show if each module is done, and what holds it.';

  @override
  String get invocation => 'tutor module-state SUBJECT';

  @override
  (int, int) get words => (1, 1);

  @override
  Future<int> act() async {
    final subject = rest.single;
    final all = parts.all;
    final key = readKey(parts.paths.keyFile, warn: parts.warn);
    final signed = key == null || !all.state.file.existsSync()
        ? const <ModuleRef, bool>{}
        : latestStates(readRows(all.state.file), key);
    for (final MapEntry(key: module, value: status) in cardStatuses(
      all.subjects,
      subject,
    ).entries) {
      final flag = switch (signed[(subject, module)]) {
        true => 'done',
        false => 'not done',
        null => 'no row',
      };
      final held = status.why.isEmpty ? '' : ' (held: ${status.why})';
      say('$module: $flag$held  [${status.live.length} live]');
    }
    return 0;
  }
}

/// `review-due SUBJECT`.
class ReviewDueCommand extends TutorCommand {
  /// At [place].
  new(super.place);

  @override
  String get name => 'review-due';

  @override
  String get description => 'Write the due times of a subject for the lock.';

  @override
  String get invocation => 'tutor review-due SUBJECT';

  @override
  (int, int) get words => (1, 1);

  @override
  Future<int> act() async {
    final subject = rest.single;
    if (!guardedSubjects.contains(subject)) return 0;
    try {
      final key = readKey(parts.paths.keyFile, warn: parts.warn);
      if (key == null) throw const LedgerError('no signing key');
      updateDue(parts.all.subjects, subject, secondsNow(), key);
    } on Exception catch (error) {
      parts.warn('review due of $subject not recorded: $error');
      return 1;
    }
    return 0;
  }
}

/// `signed-state export|absorb FILE`.
class SignedStateCommand extends TutorCommand {
  /// At [place].
  new(super.place) : super(folder: null);

  @override
  String get name => 'signed-state';

  @override
  String get description => 'Write the signed rows to a file, or read them.';

  @override
  String get invocation => 'tutor signed-state export|absorb FILE';

  @override
  (int, int) get words => (2, 2);

  @override
  Future<int> act() async {
    final [action, name] = rest;
    final file = File(name);
    if (!const {'export', 'absorb'}.contains(action)) {
      usageException('not export or absorb: $action');
    }
    try {
      if (action == 'absorb') {
        await parts.signed.absorb(
          pythonJsonDecodeBytes(file.readAsBytesSync()),
        );
      } else {
        final text = pythonJsonEncode(parts.signed.export(), sortKeys: true);
        if (!file.existsSync()) {
          file.createSync();
          makePrivate(file);
        }
        file.writeAsStringSync(text);
      }
    } on Exception catch (error) {
      parts.warn('signed state: $action failed: $error');
      return 1;
    }
    return 0;
  }
}

/// `postmortem UNIT`.
class PostmortemCommand extends TutorCommand {
  /// At [place].
  new(super.place) : super(folder: null) {
    argParser
      ..addFlag(
        'dry-run',
        negatable: false,
        help: 'print the analysis, change nothing; 75: not ready yet',
      )
      ..addFlag('retry', negatable: false, help: 'let the server try it again')
      ..addFlag('prompt', negatable: false, help: 'print what the model gets')
      ..addFlag('measure', negatable: false, help: 'print what was measured');
  }

  @override
  String get name => 'postmortem';

  @override
  String get description => 'Show or repeat the post-mortem of a unit.';

  @override
  String get invocation => 'tutor postmortem UNIT --dry-run|--retry';

  // `--dry-run run`: the work itself, which systemd starts.
  @override
  (int, int) get words => isSet('dry-run') ? (1, 2) : (1, 1);

  late final _own = PostmortemParts(parts);

  Future<int> _look(String unit) async {
    final found =
        _own.analyst.evidence
            .finished()
            .where((one) => one.unit == unit)
            .lastOrNull ??
        _own.trial.wish(unit);
    if (found == null) {
      say('no signed finish or dry-run request for $unit');
      return 2;
    }
    final known = await _own.analyst.measure(found);
    say(isSet('measure') ? measuredText(unit, known.solves) : known.question);
    return 0;
  }

  @override
  Future<int> act() async {
    final unit = rest.first;
    try {
      fileNameOf(unit);
    } on FormatException catch (error) {
      say('refused: ${error.message}');
      return 2;
    }
    if (isSet('retry')) {
      final gone = parts.postmortems.clearFailed(unit);
      say('queued: $gone failed marker(s) cleared; the worker runs $unit next');
      return 0;
    }
    if (isSet('prompt') || isSet('measure')) return await _look(unit);
    if (!isSet('dry-run')) usageException('what to do with $unit?');
    final answer = await switch (rest.elementAtOrNull(1)) {
      null || 'auto' => _own.trial.ask(unit),
      'run' => _own.trial.work(unit),
      final other => usageException('not auto or run: $other'),
    };
    say(answer.text);
    return answer.code;
  }
}

/// `apply-postmortem UNIT`.
class ApplyCommand extends TutorCommand {
  /// At [place].
  new(super.place) : super(folder: null) {
    argParser
      ..addMultiOption('module', help: 'only the cards of this module')
      ..addFlag('force', negatable: false, help: 'once more');
  }

  @override
  String get name => 'apply-postmortem';

  @override
  String get description => 'Add the approved cards of a post-mortem.';

  @override
  String get invocation => 'tutor apply-postmortem UNIT';

  @override
  (int, int) get words => (1, 1);

  @override
  Future<int> act() async {
    final answer = await PostmortemParts(parts).approved.apply(
      rest.single,
      only: {...argResults!.multiOption('module')},
      isForced: isSet('force'),
    );
    say(answer.text);
    return answer.code;
  }
}
