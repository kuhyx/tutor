/// A whole Python script in the sandbox, and what it printed.
library;

import 'dart:io';

import 'package:code_runner/src/languages.dart';
import 'package:code_runner/src/model.dart';
import 'package:code_runner/src/sandbox.dart';

const _file = 'lab.py';

/// What a script did.
typedef ScriptResult = BoxResult;

/// Runs [code] as `python3 -I -B lab.py` in a fresh folder.
///
/// No network, and `/usr` is read-only, so the packages of the system (numpy)
/// import. Throws a [RunnerError] when there is no sandbox.
Future<ScriptResult> runScript(
  String code, {
  Limits limits = const Limits(seconds: 30),
  Box box = runInBox,
}) {
  const python = Language.python3;
  final program = python.program((name) => Platform.environment[name]);
  return withFolder((folder) {
    File('${folder.path}/$_file').writeAsStringSync(code);
    return box(
      python.command(program, _file),
      folder,
      limits,
      1024 * megabyte,
      python.folders(program),
    );
  });
}
