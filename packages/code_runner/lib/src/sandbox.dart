/// One program in bubblewrap: no network, `/usr` read-only, a folder of its
/// own, and limits of time, memory, processes and files.
///
/// `bwrap` dies with the thread that started it, and a thread of Dart may end
/// at any time. So `timeout` is its parent: it lives until `bwrap` ends, and
/// kills it if this program is gone.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:code_runner/src/model.dart';
import 'package:python_compat/python_compat.dart';

/// Where the program finds its folder.
const String workFolder = '/work';

/// What a megabyte is.
const int megabyte = 1024 * 1024;

const _prlimit = '/usr/bin/prlimit';
const _rootLinks = ['/bin', '/sbin', '/lib', '/lib64'];
const _environment = {'PATH': '/usr/bin:/bin'};
const _patience = Duration(seconds: 5);
const _pause = Duration(milliseconds: 50);
const _spare = 15;

/// How a program ended.
typedef BoxResult = ({
  int exitCode,
  bool timedOut,
  String stdout,
  String stderr,
  double ms,
});

/// Runs a command in a folder, within limits and with so many bytes of memory;
/// it sees the folders in `seen` too.
typedef Box = Future<BoxResult> Function(
  List<String> command,
  Directory folder,
  Limits limits,
  int memory,
  List<String> seen,
);

List<String> _base() => [
  'bwrap', '--unshare-all', '--die-with-parent', '--new-session', //
  '--clearenv', '--ro-bind', '/usr', '/usr',
  for (final path in _rootLinks)
    ...switch (FileSystemEntity.typeSync(path, followLinks: false)) {
      .link => ['--symlink', Link(path).targetSync(), path],
      .directory => ['--ro-bind', path, path],
      _ => const <String>[],
    },
  '--proc', '/proc', '--dev', '/dev', '--tmpfs', '/tmp', //
];

List<String> _command(
  List<String> command,
  Directory folder,
  Limits limits,
  int memory,
  List<String> seen,
) => [
  ..._base(),
  for (final path in seen) ...['--ro-bind', path, path],
  '--bind', folder.path, workFolder, '--remount-ro', '/', //
  '--chdir', workFolder, '--setenv', 'HOME', workFolder, //
  '--setenv', 'PATH', '/usr/bin', '--setenv', 'LANG', 'C.UTF-8', //
  '--setenv', 'PYTHONIOENCODING', 'utf-8', '--info-fd', '3', '--', //
  _prlimit, '--as=$memory', '--nproc=${limits.processes}', //
  '--fsize=${limits.fileBytes}', '--nofile=${limits.openFiles}', //
  '--cpu=${limits.seconds.ceil() + 1}', '--core=0', '--', //
  ...command,
];

bool _works = false;

/// Throws a [RunnerError] when this PC cannot make a sandbox.
Future<void> checkSandbox() async {
  if (_works) return;
  if (!File(_prlimit).existsSync()) {
    throw const RunnerError('$_prlimit is missing (util-linux)');
  }
  final ProcessResult probe;
  try {
    final [program, ...rest] = _base();
    probe = await Process.run(program, [...rest, '/usr/bin/true']);
  } on ProcessException catch (error) {
    throw RunnerError('bubblewrap (bwrap) cannot start: ${error.message}');
  }
  if (probe.exitCode != 0) {
    final why = pythonStrip('${probe.stderr}');
    throw RunnerError('bubblewrap cannot create the sandbox: $why');
  }
  _works = true;
}

/// The first bytes of [file] as text.
Future<String> _head(File file) async {
  final bytes = [
    await for (final part in file.openRead(0, maxCapture)) ...part,
  ];
  return utf8.decode(bytes, allowMalformed: true);
}

/// The pid of the first process inside, from what `bwrap` wrote into [info].
int? _firstInside(File info) {
  try {
    return switch (jsonDecode(info.readAsStringSync())) {
      {'child-pid': final int pid} => pid,
      _ => null,
    };
  } on FormatException {
    return null; // `bwrap` has not written it yet, or only half of it.
  }
}

/// Ends the sandbox of [run], and comes back when it is empty.
///
/// The kernel lets the first process inside go only after all others, and
/// `bwrap` waits for it. So nothing writes into the folder once [run] is over.
Future<void> _kill(Process run, File info) async {
  final inside = _firstInside(info);
  if (inside != null && Process.killPid(inside, .sigkill)) {
    final ended = await run.exitCode
        .then<int?>((code) => code)
        .timeout(_patience, onTimeout: () => null);
    if (ended != null) return;
  }
  run.kill(.sigkill);
  await run.exitCode;
}

/// The [Box] that is a real sandbox.
Future<BoxResult> runInBox(
  List<String> command,
  Directory folder,
  Limits limits,
  int memory,
  List<String> seen,
) async {
  await checkSandbox();
  return await withFolder((notes) async {
    File note(String name) => File('${notes.path}/$name');
    final clock = Stopwatch()..start();
    final run = await Process.start(
      '/bin/sh',
      [
        '-c',
        r'exec "$@" <"/dev/null" >"$0/out" 2>"$0/err" 3>"$0/info"',
        notes.path,
        ...['timeout', '-s', 'KILL', '${limits.seconds.ceil() + _spare}'],
        ..._command(command, folder, limits, memory, seen),
      ],
      environment: _environment,
      includeParentEnvironment: false,
    );
    // Both are empty, but Dart keeps the pipes open until someone has read
    // them.
    unawaited(run.stdout.drain<void>());
    unawaited(run.stderr.drain<void>());
    var late = false;
    final micros = (limits.seconds * Duration.microsecondsPerSecond).round();
    final code = await run.exitCode.timeout(
      Duration(microseconds: micros),
      onTimeout: () async {
        late = true;
        await _kill(run, note('info'));
        return -ProcessSignal.sigkill.signalNumber;
      },
    );
    return (
      exitCode: code,
      timedOut: late,
      stdout: await _head(note('out')),
      stderr: await _head(note('err')),
      ms: clock.elapsedMicroseconds / 1000,
    );
  });
}

/// Gives [use] a folder of its own and deletes it after.
///
/// The last process of a sandbox may take a moment to go, so this tries for
/// two seconds.
Future<T> withFolder<T>(Future<T> Function(Directory folder) use) async {
  final folder = Directory.systemTemp.createTempSync('code-runner-');
  try {
    return await use(folder);
  } finally {
    for (var left = 40; folder.existsSync(); left--) {
      try {
        folder.deleteSync(recursive: true);
      } on FileSystemException {
        if (left == 0) rethrow;
        await Future<void>.delayed(_pause);
      }
    }
  }
}
