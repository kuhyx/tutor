/// The languages that a solution may be written in.
library;

import 'dart:io';

import 'package:code_runner/src/harness.dart';
import 'package:code_runner/src/model.dart';
import 'package:code_runner/src/sandbox.dart';
import 'package:code_runner/src/starter.dart';
import 'package:python_compat/python_compat.dart';

/// Gives the value of a variable of the environment.
typedef Environment = String? Function(String name);

/// A language, and how its programs are run.
enum Language {
  /// Python 3.
  python3('solution.py', ('harness.py', pythonHarness), 512),

  /// JavaScript.
  javascript('solution.js', ('harness.js', nodeHarness), 2048),

  /// TypeScript, without a check of its types.
  typescript('solution.cts', ('harness.js', nodeHarness), 2048);

  new(this._solution, this._harness, this._megabytes);

  /// The one that is called [name]; throws a [RunnerError].
  factory of(String name) => switch (name.toLowerCase()) {
    'python3' || 'python' => python3,
    'javascript' || 'js' => javascript,
    'typescript' || 'ts' => typescript,
    _ => throw RunnerError(
      'unsupported language ${pythonReprOf(name)}; '
      'use python3, javascript or typescript',
    ),
  };

  final String _solution;
  final (String, String) _harness;
  final int _megabytes;

  /// How much memory it may use, in bytes.
  int get memory => _megabytes * megabyte;

  /// The program that runs it, from [environment]; throws a [RunnerError].
  File program(Environment environment) {
    final (name, variable) = this == python3
        ? ('python3', 'CODE_RUNNER_PYTHON')
        : ('node', 'CODE_RUNNER_NODE');
    final places = [
      environment(variable) ?? '',
      '/usr/bin/$name',
      for (final folder in (environment('PATH') ?? '').split(':'))
        '$folder/$name',
    ];
    for (final path in places) {
      if (path.isNotEmpty && File(path).existsSync()) {
        return File(File(path).resolveSymbolicLinksSync());
      }
    }
    throw RunnerError('$name not found (set $variable)');
  }

  /// What starts [file] in the sandbox with [program].
  List<String> command(File program, String file) => [
    program.path,
    if (this == python3) ...[
      '-I',
      '-B',
    ] else ...[
      '--permission',
      '--allow-fs-read=$workFolder',
      '--allow-fs-write=$workFolder',
      '--max-old-space-size=128',
    ],
    '$workFolder/$file',
  ];

  /// What starts the harness.
  List<String> harness(File program) => [
    ...command(program, _harness.$1),
    workFolder,
  ];

  /// The folders that the sandbox needs to see for [program].
  List<String> folders(File program) => [
    if (!program.path.startsWith('/usr/')) program.parent.parent.path,
  ];

  /// Puts [code], the harness and the call of [entry] with [args] in [folder].
  void prepare(Directory folder, String code, Entry entry, List<Object?> args) {
    final (file, text) = _harness;
    final typed = this == typescript;
    final exported = entry.cls ?? entry.name;
    File('${folder.path}/$file').writeAsStringSync(text);
    File('${folder.path}/$_solution').writeAsStringSync(
      typed ? '$code\nmodule.exports = { __entry: $exported };\n' : code,
    );
    File('${folder.path}/input.json').writeAsStringSync(
      pythonJsonEncode({
        'cls': entry.cls,
        'fn': entry.name,
        'args': args,
        'typescript': typed,
      }),
    );
  }
}
