/// From the start of the lock program to its exit code.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:gatelock_window/gatelock_window.dart';
import 'package:tutor_gate/src/browser.dart';
import 'package:tutor_gate/src/gate_screen.dart';
import 'package:tutor_gate/src/tutor_hold.dart';
import 'package:tutor_gate/src/tutor_lock.dart';

/// One run of the lock.
class GateProgram {
  /// A lock until [read] says that the day is paid.
  new({
    required this.ledger,
    required this.read,
    required this.hold,
    required this.browser,
    required this.isDay,
    required this.isProduction,
    required this.screen,
    this.vt,
    this.runtimeDir,
    this.takeTurn = waitForTurn,
    this.poll = kCreditPoll,
  });

  /// The file with the minutes: a change makes the lock read again.
  final String ledger;

  /// Reads the minutes of today.
  final ReadProgress read;

  /// Keeps the tutor on the screen.
  final TutorHold hold;

  /// The browser of the user.
  final Browser browser;

  /// Whether only the credit ends it.
  final bool isDay;

  /// Whether it takes the keys, the mouse and the consoles.
  final bool isProduction;

  /// The X server.
  final XScreen screen;

  /// The consoles; null for the real ones.
  final VtSwitch? vt;

  /// The folder of the claims; null for the real one.
  final Directory? runtimeDir;

  /// Waits behind the stronger locks.
  final TakeTurn takeTurn;

  /// Between two looks at the [ledger].
  final Duration poll;

  /// Locks until the day is paid or the evening is ended. [show] draws it.
  Future<int> run(void Function(GateWindow window, Widget app) show) async {
    final policy = GrabPolicy(
      kind: isProduction ? GrabKind.global : GrabKind.local,
      disableVt: isProduction,
    );
    final window = GateWindow(
      screen: screen,
      arbiter: Arbiter(
        'tutor_gate',
        kRankEveningGate,
        grab: policy.kind.name,
        disableVt: policy.disableVt,
        runtimeDir: runtimeDir,
      ),
      vt: vt,
      policy: policy,
      onClose: hold.stop,
      takeTurn: takeTurn,
    );
    final lock = TutorLock(
      window: window,
      read: read,
      hold: hold,
      browser: browser,
      strip: tutorStrip,
      isDay: isDay,
      isProduction: isProduction,
    )..check();
    // From before its turn: a credit that comes while it waits behind another
    // lock ends it too.
    final credit = watchCredit(
      [ledger],
      isDone: lock.check,
      onCredit: window.close,
      poll: poll,
    );
    show(
      window,
      GateApp(
        window: window,
        surface: (context, at) => GateScreen(lock: lock, at: at),
      ),
    );
    await Future.any([window.open(wait: isProduction), window.closed]);
    await window.closed;
    credit.cancel();
    return lock.exitCode;
  }
}
