/// The runner does with each program what the one in Python does.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:code_runner/code_runner.dart';
import 'package:python_compat/python_compat.dart';
import 'package:test/test.dart';

import 'programs.dart';

Future<Map<String, Object?>> _python(Object job) async {
  final run = await Process.start(
    'python3',
    ['test/runner_twin.py'],
    environment: {'PYTHONPATH': '.', 'PYTHONDONTWRITEBYTECODE': '1'},
  );
  run.stdin.write(jsonEncode(job));
  await run.stdin.close();
  final (out, err) = await (
    run.stdout.transform(utf8.decoder).join(),
    run.stderr.transform(utf8.decoder).join(),
  ).wait;
  expect(await run.exitCode, 0, reason: err);
  return jsonDecode(out) as Map<String, Object?>;
}

Object? _plain(Object? value) => jsonDecode(pythonJsonEncode(value));

Object _entry(String language, String text) {
  try {
    final (:cls, :name, :params) = parseStarter(language, text);
    return [cls, name, params];
  } on RunnerError catch (error) {
    return error.message;
  }
}

void main() {
  final secret = File('${Directory.systemTemp.path}/code-runner-secret');

  setUpAll(() => secret.writeAsStringSync('the secret of the host'));
  tearDownAll(secret.deleteSync);

  test('starter code and examples are read as in Python', () async {
    final said = await _python({
      'starters': [
        for (final (language, text) in starters) [language, text],
      ],
      'statements': statements,
      'runs': const <Object?>[],
      'scripts': const <Object?>[],
    });
    for (final (at, (language, text)) in starters.indexed) {
      expect(
        _entry(language, text),
        (said['starters']! as List<Object?>)[at],
        reason: text,
      );
    }
    final skipped = <String>[];
    for (final (at, text) in statements.indexed) {
      expect(
        _plain({
          'starter': extractStarter(text),
          'examples': [
            for (final example in parseExamples(text, warn: skipped.add))
              [
                example.n, example.args, example.expected, //
                example.order.name,
              ],
          ],
        }),
        (said['statements']! as List<Object?>)[at],
        reason: text,
      );
    }
    expect(skipped, hasLength(3));
  });

  test('solutions end as in Python', () async {
    final said = await _python({
      'starters': const <Object?>[],
      'statements': const <Object?>[],
      'runs': [
        for (final (_, language, starter, code, examples) in runs(secret.path))
          {
            'language': language,
            'starter': starter,
            'code': code,
            'examples': [
              for (final (args, expected, order) in examples)
                {'args': args, 'expected': expected, 'order': order.name},
            ],
          },
      ],
      'scripts': const <Object?>[],
    });
    for (final (at, (name, language, starter, code, examples)) in runs(
      secret.path,
    ).indexed) {
      final results = await runExamples(language, code, starter, [
        for (final (index, (args, expected, order)) in examples.indexed)
          Example(index + 1, args, expected, order),
      ]);
      expect(
        _plain([
          for (final result in results)
            [result.actual, result.ok, result.stdout, result.error],
        ]),
        (said['runs']! as List<Object?>)[at],
        reason: name,
      );
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('scripts end as in Python', () async {
    final said = await _python({
      'starters': const <Object?>[],
      'statements': const <Object?>[],
      'runs': const <Object?>[],
      'scripts': scripts(secret.path),
    });
    for (final (at, code) in scripts(secret.path).indexed) {
      final done = await runScript(code, limits: const Limits(seconds: 3));
      expect(
        [done.exitCode, done.timedOut, done.stdout, done.stderr],
        (said['scripts']! as List<Object?>)[at],
        reason: code,
      );
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('a script may take longer than a thread of Dart lives', () async {
    final done = await runScript(
      "import time\ntime.sleep(12)\nprint('done')\n",
    );
    expect((done.exitCode, done.stdout), (0, 'done\n'), reason: done.stderr);
  });

  test('nothing is left of a sandbox that was ended', () async {
    for (var run = 0; run < 4; run++) {
      final folder = Directory.systemTemp;
      Set<String> boxes() => {
        for (final entry in folder.listSync())
          if (entry.path.contains('code-runner-') && entry.path != secret.path)
            entry.path,
      };
      final before = boxes();
      final done = await runScript(
        'import os, time\n'
        'for _ in range(5): os.fork()\n'
        'n = 0\n'
        'while True:\n'
        "    n += 1; open(f'junk-{os.getpid()}-{n % 50}', 'w').close()\n"
        "    'mark-of-the-runner-test'\n",
        limits: const Limits(seconds: 1),
      );
      expect(done.timedOut, isTrue);
      expect(boxes().difference(before), isEmpty);
    }
  });

  test('a sandbox that cannot start is told', () async {
    await expectLater(
      runExamples('cobol', '', '', const []),
      throwsA(
        isA<RunnerError>().having(
          (error) => error.message,
          'message',
          "unsupported language 'cobol'; "
              'use python3, javascript or typescript',
        ),
      ),
    );
  });
}
