/// `tutor_gate --evening|--day [--production]`: the lock until the minutes of
/// the day are learned.
///
/// Only `tutor gate` starts it, after its checks. The exit code is 0 when the
/// quota is paid, `EveningExit.endEvening` when the user ended the evening,
/// else it broke.
library;

import 'dart:io';

import 'package:gatelock_window/gatelock_window.dart';
import 'package:tutor_gate/src/browser.dart';
import 'package:tutor_gate/src/gate_program.dart';
import 'package:tutor_gate/src/tutor_hold.dart';
import 'package:tutor_server/gate_window.dart';

void main(List<String> arguments) {
  final errors = ErrorReporter(app: 'tutor', repo: 'kuhyx/tutor');
  runLock(errors, (run) {
    final environment = Platform.environment;
    final paths = LedgerPaths.ofUser(environment);
    return GateProgram(
      ledger: paths.ledger.path,
      read: () =>
          readProgress(paths, Day.of(DateTime.now()), warn: warnOnStderr),
      hold: TutorHold(holdProgram(environment), environment: environment),
      browser: Browser(environment),
      isDay: arguments.contains('--day'),
      isProduction: arguments.contains('--production'),
      screen: GtkXScreen(),
    ).run(run.show);
  });
}
