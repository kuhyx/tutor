/// Decides whether the lock comes, and starts its window.
library;

import 'dart:io';

import 'package:earned_time/earned_time.dart' show EarnedTime, Registry, tutor;
import 'package:gatelock/gatelock.dart';
import 'package:python_compat/python_compat.dart' show Day;
import 'package:tutor_server/src/gate/gate_progress.dart';
import 'package:tutor_server/src/ledger_io.dart';

/// How long the lock of the evening waits for a screen.
const Duration kScreenPatience = Duration(seconds: 10);

/// Shows the window until it is over; gives its exit code. Only one that is
/// for real takes the keys and the consoles.
typedef ShowGate = Future<int> Function({
  required bool isDay,
  required bool isProduction,
});

/// Waits for an X server; false at the limit.
typedef WaitForScreen = Future<bool> Function({Duration? limit});

Future<bool> _wait({Duration? limit}) => waitForXServer(limit: limit);

/// The lock of the tutor: what comes before its window.
class GateStarter {
  /// Over the ledger at [paths].
  new({
    required this.paths,
    required this.earned,
    required this.show,
    required this.warn,
    this.waitForScreen = _wait,
    this.clock = DateTime.now,
    this.skip = morningSkip,
    this.lockdown = eveningLockdownToday,
  });

  /// Where the ledger and the key are.
  final LedgerPaths paths;

  /// What today earns, with the focus projects.
  final EarnedTime earned;

  /// Shows the window.
  final ShowGate show;

  /// Gets what goes to the journal.
  final void Function(String line) warn;

  /// Waits for the login.
  final WaitForScreen waitForScreen;

  /// Tells the time.
  final DateTime Function() clock;

  /// The skip that the morning earned.
  final Future<MorningSkip?> Function({required bool wait}) skip;

  /// When the night lockdown of today was.
  final DateTime? Function() lockdown;

  /// Why the lock of the day must not come now, or null.
  Future<String?> dayHold({required bool wait}) async {
    final today = Day.of(clock());
    if (!earned.earnersFor(today).any((one) => one.name == tutor.name)) {
      return 'no tutor earner today';
    }
    if (await skip(wait: wait) case final earnedSkip?) return '$earnedSkip';
    return switch (lockdown()) {
      null => null,
      final at => 'night lockdown locked at ${_hourOf(at)}',
    };
  }

  static String _hourOf(DateTime at) =>
      [at.hour, at.minute].map((part) => '$part'.padLeft(2, '0')).join(':');

  /// The lock of the evening: no window on a paid day, else until it is paid
  /// or the user ends the evening. Without a screen [EveningExit.noX].
  Future<int> evening({required bool isProduction}) =>
      _lock(isDay: false, isProduction: isProduction);

  /// The lock of the day: nothing when something holds it, else as [evening],
  /// but only the credit ends it.
  ///
  /// At boot its timer comes before the login, and the login screen lets no
  /// other program in. So it waits without a limit, and only then asks what
  /// holds it: that may have changed.
  Future<int> day({required bool isProduction}) async {
    await waitForScreen();
    final why = await dayHold(wait: isProduction);
    if (why != null) {
      warn('tutor day gate not locking: $why');
      return EveningExit.ok;
    }
    return await _lock(isDay: true, isProduction: isProduction);
  }

  Future<int> _lock({required bool isDay, required bool isProduction}) async {
    final progress = readProgress(paths, Day.of(clock()), warn: warn);
    if (progress != null && progress.paid) {
      warn('tutor quota paid today (${progress.minutes} min); no window');
      return EveningExit.ok;
    }
    if (!await waitForScreen(limit: kScreenPatience)) {
      warn('no X server within ${kScreenPatience.inSeconds} s; no window');
      return EveningExit.noX;
    }
    return await show(isDay: isDay, isProduction: isProduction);
  }
}

/// Starts the [program] with the window and waits for it. It is a program of
/// its own, as it needs Flutter and the server does not.
Future<int> startGate(
  File program, {
  required bool isDay,
  required bool isProduction,
}) async {
  final gate = await Process.start(program.path, [
    if (isDay) '--day' else '--evening',
    if (isProduction) '--production',
  ], mode: ProcessStartMode.inheritStdio);
  // Who stops this program stops the lock: it must not stay there alone.
  final signals = [
    for (final signal in [ProcessSignal.sigterm, ProcessSignal.sigint])
      signal.watch().listen(gate.kill),
  ];
  final code = await gate.exitCode;
  for (final signal in signals) {
    await signal.cancel();
  }
  // A signal gives a negative code, and `exit` keeps only the low byte.
  return code < 0 ? 128 - code : code;
}
