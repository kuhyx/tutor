/// Runs his solution on the examples of a problem.
library;

import 'dart:async';
import 'dart:io';

import 'package:code_runner/code_runner.dart';
import 'package:python_compat/python_compat.dart';
import 'package:sql_drills/sql_drills.dart' hide Example;
import 'package:tutor_server/src/coach/coach.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/sql/drill_desk.dart';
import 'package:tutor_server/src/sql/drill_view.dart';
import 'package:tutor_server/src/store.dart';

const _nothingToRun = <String, Object?>{
  'ok': true,
  'no_examples': true,
  'examples': <Object?>[],
};

/// [runExamples] without its limits.
typedef RunCode = Future<List<CaseResult>> Function(
  String language,
  String code,
  String starter,
  List<Example> examples,
);

/// The databases and the sandbox.
class SolutionRun {
  /// SQL runs on [desk], all else with [runCode].
  const new(this.desk, {required this.warn, this.runCode = runExamples});

  /// The databases.
  final DrillDesk desk;

  /// Gets a line for the log.
  final void Function(String line) warn;

  /// The sandbox.
  final RunCode runCode;

  /// How [code] does on each example of [statement]: `ok`, `examples`, and
  /// `no_examples` or an `error`. A [RequestError] when it could not run.
  Future<Json> call(
    String language,
    String code,
    String statement,
    String starter,
  ) async {
    try {
      return sqlLanguages.contains(language)
          ? await _sql(language, code, statement)
          : await _code(language, code, statement, starter);
    } on SqlDrillsError catch (error, trace) {
      Error.throwWithStackTrace(_down(error), trace);
    } on IOException catch (error, trace) {
      Error.throwWithStackTrace(_down(error), trace);
    } on TimeoutException catch (error, trace) {
      Error.throwWithStackTrace(_down(error), trace);
    }
  }

  Future<Json> _sql(String language, String code, String statement) async {
    final List<RunResult> results;
    try {
      results = await desk.problem(statement, code, Dialect.of(language));
    } on NoExamplesError catch (error) {
      warn('no examples parsed from the statement: $error');
      return _nothingToRun;
    }
    final error = results
        .map((one) => one.error ?? '')
        .where((error) => error.isNotEmpty)
        .firstOrNull;
    return {
      'ok': error == null,
      'error': error,
      'examples': [
        for (final (at, one) in results.indexed)
          <String, Object?>{
            'n': at + 1,
            ...runJson(one),
            'ok': one.ok && one.match,
          },
      ],
    };
  }

  Future<Json> _code(
    String language,
    String code,
    String statement,
    String starter,
  ) async {
    final examples = parseExamples(statement, warn: warn);
    if (examples.isEmpty) return _nothingToRun;
    try {
      return {
        'ok': true,
        'examples': [
          for (final one in await runCode(language, code, starter, examples))
            _caseJson(one),
        ],
      };
    } on RunnerError catch (error) {
      warn('the sandbox refused the run: $error');
      return {
        'ok': false,
        'error': error.message,
        'examples': const <Object?>[],
      };
    }
  }
}

RequestError _down(Object error) => RequestError(
  .workerError,
  'the code runner failed: $error',
  mayRetry: true,
);

String _shown(Object? value) =>
    firstChars(pythonJsonEncode(value, ascii: false), 200);

Json _caseJson(CaseResult got) {
  final error = got.error ?? '';
  return {
    'n': got.example.n,
    'ok': got.ok,
    'input': _shown(got.example.args),
    'expected': _shown(got.example.expected),
    if (error.isNotEmpty)
      'error': error
    else if (!got.ok)
      'got': _shown(got.actual),
  };
}
