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
Future<Object?> askPython(String script, Object? job) async {
  final run = await Process.start(
    _python,
    ['test/$script'],
    environment: {'PYTHONPATH': '../..', 'PYTHONDONTWRITEBYTECODE': '1'},
  );
  run.stdin.write(jsonEncode(job));
  await run.stdin.close();
  final (out, err) = await (
    run.stdout.transform(utf8.decoder).join(),
    run.stderr.transform(utf8.decoder).join(),
  ).wait;
  expect(await run.exitCode, 0, reason: err);
  return jsonDecode(out);
}
