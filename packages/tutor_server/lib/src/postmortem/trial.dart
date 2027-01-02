/// The trial run: the analysis of a unit so far, and nothing changes but
/// `dry/UNIT.json`.
///
/// leetcode-guard signs the wish and asks for the result. The model takes
/// longer than its call may, so the work runs as a unit of systemd, and the
/// answer is "pending" until the result of that wish is there.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/postmortem/analysis.dart';
import 'package:tutor_server/src/postmortem/evidence.dart';
import 'package:tutor_server/src/postmortem/pm_files.dart';
import 'package:tutor_server/src/postmortem/shown.dart';
import 'package:tutor_server/src/store.dart';

/// The exit code for "ask again".
const pendingCode = 75;

const _handedOn = ['TUTOR_DATA', 'TUTOR_KEY', 'TUTOR_GUARD_DATA', 'HOME'];

/// Runs a program; its exit code.
typedef RunProgram = Future<int> Function(List<String> command);

Future<int> _run(List<String> command) async =>
    (await Process.run(command.first, command.sublist(1))).exitCode;

/// What to print, and the exit code.
typedef TrialAnswer = ({int code, String text});

/// The trial runs.
class Trial {
  /// [program] starts the tutor; it gets `postmortem UNIT --dry-run run`.
  const new(
    this.analyst,
    this.files, {
    required this.program,
    required this.environment,
    this.run = _run,
  });

  /// Makes the analysis.
  final Analyst analyst;

  /// Where the wish and the result are.
  final PostmortemFiles files;

  /// The program and its first arguments.
  final List<String> program;

  /// Parts of it go to the unit.
  final Map<String, String> environment;

  /// Calls systemd.
  final RunProgram run;

  /// The newest signed wish for [unit].
  FinishedUnit? wish(String unit) =>
      (analyst.evidence.signedRows(files.wishes, 'unit_preview') ?? const [])
          .map(FinishedUnit.of)
          .nonNulls
          .where((one) => one.unit == unit)
          .lastOrNull;

  Json? _result(String unit) {
    final file = files.trial(unit);
    if (!file.existsSync()) return null;
    try {
      final found = pythonJsonDecodeBytes(file.readAsBytesSync());
      return found is Json ? found : null;
    } on Exception catch (error) {
      analyst.all.warn('post-mortem dry run: no result for $unit yet: $error');
      return null;
    }
  }

  void _save(String unit, Json result) {
    final file = files.trial(unit);
    file.parent.createSync(recursive: true);
    File('${file.path}.tmp')
      ..writeAsStringSync(pythonJsonEncode(result, indent: 1))
      ..renameSync(file.path);
  }

  static TrialAnswer _noWish(String unit) =>
      (code: 2, text: 'no signed dry-run request for $unit');

  /// Makes the analysis now, and keeps it.
  Future<TrialAnswer> work(String unit) async {
    final wished = wish(unit);
    if (wished == null) return _noWish(unit);
    final Json analysis;
    try {
      analysis = await analyst.analyse(wished);
    } on Exception catch (error) {
      analyst.all.warn('post-mortem dry run of $unit failed: $error');
      _save(unit, {'request_at': wished.at, 'error': '$error'});
      return (code: 1, text: 'failed: $error');
    }
    _save(unit, {'request_at': wished.at, 'analysis': analysis});
    return (code: 0, text: analysisText(analysis));
  }

  /// The result for the newest wish; the first time it starts the work.
  Future<TrialAnswer> ask(String unit) async {
    final wished = wish(unit);
    if (wished == null) return _noWish(unit);
    final result = _result(unit);
    if (result != null && result['request_at'] == wished.at) {
      return result.containsKey('error')
          ? (code: 1, text: 'failed: ${pythonStrOf(result['error'])}')
          : (code: 0, text: analysisText(result['analysis']! as Json));
    }
    final name = 'tutor-postmortem-dry-${fileNameOf(unit)}';
    if (await run(['systemctl', '--user', 'is-active', '--quiet', name]) == 0) {
      return (code: pendingCode, text: 'pending: $name is running');
    }
    final started = await run([
      'systemd-run',
      '--user',
      '--collect',
      '--unit=$name',
      '--working-directory=${Directory.current.path}',
      for (final key in _handedOn)
        if (environment[key] case final value?) '-E$key=$value',
      ...program,
      'postmortem',
      unit,
      '--dry-run',
      'run',
    ]);
    return started == 0
        ? (code: pendingCode, text: 'pending: started $name')
        : (code: 1, text: 'failed: could not start $name');
  }
}
