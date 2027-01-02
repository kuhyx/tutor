/// A solution against each example of its problem.
library;

import 'dart:convert';
import 'dart:io';

import 'package:code_runner/src/compare.dart';
import 'package:code_runner/src/languages.dart';
import 'package:code_runner/src/model.dart';
import 'package:code_runner/src/sandbox.dart';
import 'package:code_runner/src/starter.dart';
import 'package:python_compat/python_compat.dart';

const _longestError = 200;
final _outOfMemory = RegExp(
  'out of memory|allocation failed',
  caseSensitive: false,
);

/// The arguments of [example] in the order of [entry]; null when they are not
/// as many.
List<Object?>? _positional(Example example, Entry entry) {
  final (args, params) = (example.args, entry.params);
  if (args.length != params.length) return null;
  return params.every(args.containsKey)
      ? [for (final name in params) args[name]]
      : [...args.values];
}

/// Whether [text] has more brackets inside each other than an answer may have.
bool _nestsTooDeep(String text) {
  var (depth, inText, escaped) = (0, false, false);
  for (final unit in text.codeUnits) {
    if (inText) {
      inText = escaped || unit != 0x22;
      escaped = !escaped && unit == 0x5c;
      continue;
    }
    if (unit == 0x22) inText = true;
    if (unit == 0x5b || unit == 0x7b) depth++;
    if (unit == 0x5d || unit == 0x7d) depth--;
    if (depth > maxDepth) return true;
  }
  return false;
}

/// What the harness wrote. The folder is the solution's: a link that it put
/// there is not followed.
Map<String, Object?>? _answerIn(Directory folder) {
  final file = File('${folder.path}/result.json');
  final type = FileSystemEntity.typeSync(file.path, followLinks: false);
  if (type != FileSystemEntityType.file) return null;
  try {
    final open = file.openSync();
    final List<int> bytes;
    try {
      bytes = open.readSync(maxCapture * 16);
    } finally {
      open.closeSync();
    }
    final text = utf8.decode(bytes);
    if (_nestsTooDeep(text)) return null;
    final answer = pythonJsonDecode(text);
    return answer is Map<String, Object?> && answer.containsKey('ok')
        ? answer
        : null;
  } on FileSystemException {
    return null; // It took the right to read away.
  } on FormatException {
    return null;
  }
}

String _crash(BoxResult box) => _outOfMemory.hasMatch(box.stderr)
    ? 'MemoryLimitExceeded'
    : 'Crashed (exit ${box.exitCode})';

CaseResult _judge(Example example, Directory folder, BoxResult box) {
  final answer = box.timedOut ? null : _answerIn(folder);
  if (answer == null) {
    return CaseResult(
      example,
      stdout: box.stdout,
      error: box.timedOut ? 'TimeLimitExceeded' : _crash(box),
      ms: box.ms,
    );
  }
  final said = switch (answer['ms']) {
    final num ms => ms.toDouble(),
    final BigInt ms => ms.toDouble(),
    _ => double.infinity,
  };
  final ms = said.isInfinite ? box.ms : said;
  if (answer['ok'] != true) {
    final error = answer.containsKey('error')
        ? pythonStrOf(answer['error'])
        : 'Error';
    return CaseResult(
      example,
      stdout: box.stdout,
      error: headOfText(error, _longestError),
      ms: ms,
    );
  }
  final actual = answer['value'];
  return CaseResult(
    example,
    actual: actual,
    ok:
        !isTooDeep(example.expected) &&
        matches(example.expected, actual, example.order),
    stdout: box.stdout,
    ms: ms,
  );
}

/// Runs [code] in [language] on each of [examples], one sandbox for each.
///
/// [starter] says which function is called. Throws a [RunnerError] when the
/// language, the starter code or the sandbox cannot be used.
Future<List<CaseResult>> runExamples(
  String language,
  String code,
  String starter,
  List<Example> examples, {
  Limits limits = const Limits(),
  Box box = runInBox,
}) async {
  final spoken = Language.of(language);
  final entry = parseStarter(spoken.name, starter);
  final program = spoken.program((name) => Platform.environment[name]);
  final results = <CaseResult>[];
  for (final example in examples) {
    final args = _positional(example, entry);
    if (args == null) {
      final (given, wanted) = (example.args.length, entry.params.length);
      results.add(
        CaseResult(
          example,
          error:
              'ArgumentError: example gives $given arguments, '
              '${entry.name} takes $wanted',
        ),
      );
      continue;
    }
    results.add(
      await withFolder((folder) async {
        spoken.prepare(folder, code, entry, args);
        final done = await box(
          spoken.harness(program),
          folder,
          limits,
          spoken.memory,
          spoken.folders(program),
        );
        return _judge(example, folder, done);
      }),
    );
  }
  return results;
}
