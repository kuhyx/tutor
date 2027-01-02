/// The rules of the /leetcode coach: `leetcode-coach call <name>`.
///
/// The coach is a program of leetcode-guard, which its deploy puts under
/// `~/.local/bin`. Both sides write one JSON object per line: this side the
/// arguments, the program its `result` or `error`. Before that it may write an
/// `ask`, which this side answers with its own model.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';

/// Why the program did not do what it was asked.
enum CoachFault {
  /// There is no such problem, or it is not public.
  lookup,

  /// The network, a file, or no answer in time.
  os,

  /// It refuses what it was given.
  value,

  /// Anything else.
  runtime,
}

/// A call that gave no result.
class CoachError implements Exception {
  /// Because of [message].
  const new(this.fault, this.message);

  /// What kind it is.
  final CoachFault fault;

  /// Why.
  final String message;

  @override
  String toString() => message;
}

const _silent = Duration(seconds: 60);
// `check` asks the free models when this side has no answer, and `cards` talks
// to Anki.
const _slow = {
  'check': Duration(seconds: 220),
  'cards': Duration(seconds: 120),
  'log': Duration(seconds: 5),
};

/// Runs the program.
class CoachProgram {
  /// The one under [home]; [warn] gets what it writes of its own errors.
  const new(this.home, {required this.warn, this.start = Process.start});

  /// The home of the user.
  final Directory home;

  /// Gets a line for the log.
  final void Function(String line) warn;

  /// Starts a program with its words.
  final Future<Process> Function(String program, List<String> words) start;

  /// Where it is. Throws a [RequestError] when it is not installed.
  String get command {
    final path = '${home.path}/.local/bin/leetcode-coach';
    final stat = FileStat.statSync(path);
    if (stat.type != FileSystemEntityType.file || stat.mode & 0x49 == 0) {
      throw const RequestError(
        .workerError,
        'leetcode-coach is not installed on the worker',
      );
    }
    return path;
  }

  /// What the rule [name] gives for [given].
  ///
  /// It may put a question to [model]. What the model throws is told to the
  /// program, which then asks the free models. Throws a [CoachError].
  Future<Object?> call(
    String name, [
    Json given = const {},
    AskModel? model,
  ]) async {
    final program = command;
    final Process run;
    try {
      run = await start(program, ['call', name]);
    } on ProcessException catch (error, trace) {
      Error.throwWithStackTrace(CoachError(.os, error.message), trace);
    }
    final ended = run.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .forEach((line) => warn('leetcode-coach: $line'));
    final lines = StreamIterator(
      run.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter()),
    );
    // It may end before it read all: what it wrote, or its exit, says why.
    unawaited(
      run.stdin.done.then<void>(
        (_) {},
        onError: (Object error) => warn('leetcode-coach stopped reading'),
      ),
    );
    try {
      run.stdin.writeln(pythonJsonEncode(given));
      var got = await _next(run, lines, name);
      while (got.containsKey('ask')) {
        final said = await _answer(model, got['ask']! as Json);
        run.stdin.writeln(pythonJsonEncode(said));
        got = await _next(run, lines, name);
      }
      if (got['error'] case final Json error) {
        throw CoachError(
          CoachFault.values.asNameMap()[error['kind']] ?? CoachFault.runtime,
          '${error['message']}',
        );
      }
      return got['result'];
    } finally {
      try {
        await run.stdin.close();
      } on IOException catch (error) {
        warn('leetcode-coach closed early: $error');
      }
      await lines.cancel();
      await run.exitCode;
      await ended;
    }
  }

  Future<Json> _answer(AskModel? model, Json question) async {
    try {
      if (model == null) throw StateError('this call has no model to ask');
      return {
        'answer': await model(
          question['system']! as String,
          question['prompt']! as String,
          question['schema']! as Json,
        ),
      };
    } on Object catch (error) {
      warn("the coach's question has no answer: $error");
      return {'error': '$error'};
    }
  }

  Future<Json> _next(
    Process run,
    StreamIterator<String> lines,
    String name,
  ) async {
    final limit = _slow[name] ?? _silent;
    final bool isThere;
    try {
      isThere = await lines.moveNext().timeout(limit);
    } on TimeoutException catch (_, trace) {
      run.kill(ProcessSignal.sigkill);
      Error.throwWithStackTrace(
        CoachError(
          .os,
          'leetcode-coach $name gave no answer in ${limit.inSeconds} s',
        ),
        trace,
      );
    }
    if (!isThere) {
      throw CoachError(
        .runtime,
        'leetcode-coach $name ended without an answer '
        '(exit ${await run.exitCode})',
      );
    }
    try {
      return pythonJsonDecode(lines.current)! as Json;
    } on FormatException catch (error, trace) {
      Error.throwWithStackTrace(CoachError(.value, error.message), trace);
    }
  }
}
