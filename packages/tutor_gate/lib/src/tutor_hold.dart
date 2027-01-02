/// Keeps the tutor on the screen while the lock is stood down.
///
/// `exercise_hold` of leetcode-guard shows the tutor in fullscreen, with the
/// shortcuts of i3 off. The pipe to its stdin is the safety line: the hold ends
/// when the pipe closes, so a lock that dies, however it dies, gives the PC
/// back.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:gatelock_window/gatelock_window.dart' show warnOnStderr;

/// How long the program and i3 get to answer: a hung i3 costs this much once.
const Duration kHoldAnswer = Duration(seconds: 2);

/// The start page of the tutor.
const kHomeRoute = '/';

/// The live `exercise_hold` of leetcode-guard.
String holdProgram(Map<String, String> environment) =>
    '${environment['HOME'] ?? ''}/.local/lib/leetcode-guard/current/hold/bin/'
    'exercise_hold';

/// Starts and stops the one hold of this lock.
class TutorHold {
  /// The program is at [program]; nothing runs before [start].
  new(
    this.program, {
    required Map<String, String> environment,
    this.patience = kHoldAnswer,
  }) : _environment = {...environment}..remove('I3SOCK');

  /// The path of `exercise_hold`.
  final String program;

  /// How long an answer may take.
  final Duration patience;

  // Without I3SOCK, i3-msg asks the i3 of DISPLAY. A lock on a hidden screen
  // would otherwise hold the real one.
  final Map<String, String> _environment;

  bool _isBroken = false;
  int _turn = 0;
  Process? _process;

  /// Whether the screen is held now.
  bool get isActive => _process != null;

  /// Whether a hold can work here: it is built, has not failed, and i3 is set
  /// up for it.
  Future<bool> ready() async {
    if (_isBroken || !File(program).existsSync()) return false;
    return await _answer(program, ['--check']) == 0;
  }

  /// Holds the tutor; false when it did not start. [onLost] runs if the hold
  /// ends by itself.
  Future<bool> start(void Function() onLost) async {
    stop();
    final turn = _turn;
    final Process process;
    try {
      process = await _spawn(program, ['--tutor', kHomeRoute]);
    } on ProcessException catch (error) {
      warnOnStderr('could not hold the tutor on the screen: $error');
      _isBroken = true;
      return false;
    }
    _log(process.stdout);
    _log(process.stderr);
    unawaited(process.stdin.done.then<void>((_) {}, onError: _pipeBroke));
    if (turn != _turn) {
      // Stopped while it was starting.
      _release(process);
      return false;
    }
    _process = process;
    unawaited(
      process.exitCode.then((code) async {
        if (_process != process) return; // Stopped on purpose.
        warnOnStderr('the hold of the screen ended with $code');
        await _giveUp();
        onLost();
      }),
    );
    return true;
  }

  /// Lets go of the screen; it does not wait for the end.
  void stop() {
    _turn++;
    final process = _process;
    _process = null;
    if (process != null) _release(process);
  }

  /// It failed: never again in this lock, and the shortcuts of i3 work again.
  /// A hold that was killed has not seen to that.
  Future<void> _giveUp() async {
    _isBroken = true;
    stop();
    await _answer('i3-msg', ['mode "default"']);
  }

  static void _release(Process process) {
    unawaited(process.stdin.close().then<void>((_) {}, onError: _pipeBroke));
    process.kill();
  }

  static void _pipeBroke(Object error) =>
      warnOnStderr('the hold of the screen took no more input: $error');

  static void _log(Stream<List<int>> output) => output
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .listen((line) => warnOnStderr('hold: $line'));

  Future<Process> _spawn(String command, List<String> arguments) =>
      Process.start(
        command,
        arguments,
        environment: _environment,
        includeParentEnvironment: false,
      );

  /// The exit code, or null when there was no answer.
  Future<int?> _answer(String command, List<String> arguments) async {
    final Process process;
    try {
      process = await _spawn(command, arguments);
    } on ProcessException catch (error) {
      warnOnStderr('no answer from $command: $error');
      return null;
    }
    unawaited(process.stdout.drain<void>());
    unawaited(process.stderr.drain<void>());
    return await process.exitCode
        .then<int?>((code) => code)
        .timeout(
          patience,
          onTimeout: () {
            warnOnStderr('no answer from $command in ${patience.inSeconds} s');
            process.kill(ProcessSignal.sigkill);
            return null;
          },
        );
  }
}
