/// Runs the Python twin for a test: one JSON job in, its answer out.
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// The Python of `uv`, as the server needs packages that the system lacks.
final String _python =
    Platform.environment['TUTOR_PYTHON'] ??
    '${Platform.environment['HOME']}/src/tutor/.venv/bin/python';

/// What `test/[script]` prints for [job].
///
/// It gets a home of its own: what a test makes up must never reach the caches
/// and the data of the user.
Future<Object?> askPython(String script, Object? job) async =>
    await (await startPython(script, job)).answer;

/// As [askPython], but ends once Python has the job, so that a long one runs
/// beside the Dart side.
Future<({Future<Object?> answer})> startPython(
  String script,
  Object? job,
) async {
  final home = Directory.systemTemp.createTempSync('tutor_twin_home');
  addTearDown(() => home.deleteSync(recursive: true));
  final run = await Process.start(
    _python,
    ['test/$script'],
    environment: {
      'PYTHONPATH': '../..',
      'PYTHONDONTWRITEBYTECODE': '1',
      'HOME': home.path,
    },
  );
  final answer = _answerOf(run);
  try {
    run.stdin.write(jsonEncode(job));
    await run.stdin.close();
  } on SocketException catch (error) {
    // It ended before it read the job: what it wrote says why.
    await answer;
    printOnFailure('$error');
    rethrow;
  }
  return (answer: answer);
}

Future<Object?> _answerOf(Process run) async {
  final (out, err) = await (
    run.stdout.transform(utf8.decoder).join(),
    run.stderr.transform(utf8.decoder).join(),
  ).wait;
  expect(await run.exitCode, 0, reason: err);
  return jsonDecode(out);
}
